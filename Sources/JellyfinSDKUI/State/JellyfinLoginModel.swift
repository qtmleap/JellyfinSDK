import Foundation
import JellyfinSDK
import Observation

/// State of the two step sign-in flow: verify a server, then authenticate against it.
///
/// Actions return the `Task` doing the work so callers can await completion.
@MainActor
@Observable
public final class JellyfinLoginModel {
    public enum Step: Equatable, Sendable {
        case server
        case signIn
    }

    public let configuration: JellyfinLoginConfiguration
    /// Why the user was sent back here, in re-authentication mode. Gone once the server is changed.
    public internal(set) var expiredMessage: String?

    public internal(set) var step: Step = .server
    public var serverInput = "" {
        didSet {
            if oldValue != serverInput {
                serverInputDidChange()
            }
        }
    }

    public var username = "" {
        didSet {
            if oldValue != username {
                errorMessage = nil
            }
        }
    }

    public var password = "" {
        didSet {
            if oldValue != password {
                errorMessage = nil
            }
        }
    }

    public internal(set) var discoveredServer: DiscoveredServer?
    public internal(set) var isConnecting = false
    public internal(set) var isSigningIn = false
    /// `true` while `onAuthenticated` runs. Nothing cancels it, so the host can finish persisting.
    public internal(set) var isFinalizing = false
    public internal(set) var errorMessage: String?
    /// Outlives `errorMessage`: tells the view that a submission failed, not what to show.
    private(set) var lastFailure: JellyfinLoginFailure?
    /// `nil` while the Quick Connect sheet is hidden.
    public internal(set) var quickConnect: JellyfinQuickConnectState?
    public internal(set) var toastMessage: String?
    var isQuickConnectRejected = false

    @ObservationIgnored let provider: any JellyfinAuthProvider
    @ObservationIgnored let pollInterval: Duration
    @ObservationIgnored let maxPolls: Int
    @ObservationIgnored let toastDuration: Duration
    @ObservationIgnored let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored let writeClipboard: @MainActor @Sendable (String) -> Void

    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var connectGeneration = 0
    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var signInGeneration = 0
    @ObservationIgnored var quickConnectTask: Task<Void, Never>?
    @ObservationIgnored var quickConnectGeneration = 0
    @ObservationIgnored var toastTask: Task<Void, Never>?

    public init(
        configuration: JellyfinLoginConfiguration,
        provider: any JellyfinAuthProvider,
        pollInterval: Duration = .seconds(2),
        maxPolls: Int = 150,
        toastDuration: Duration = .seconds(2),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        writeClipboard: (@MainActor @Sendable (String) -> Void)? = nil,
    ) {
        self.configuration = configuration
        self.provider = provider
        self.pollInterval = pollInterval
        self.maxPolls = maxPolls
        self.toastDuration = toastDuration
        self.sleep = sleep
        self.writeClipboard = writeClipboard ?? { AuthPlatform.copy($0) }

        switch configuration.mode {
            case let .standard(initialServerURL):
                expiredMessage = nil
                serverInput = initialServerURL?.absoluteString ?? ""
            case let .reauthenticate(server, serverURL, knownUsername, message, _):
                expiredMessage = message
                serverInput = serverURL.absoluteString
                username = knownUsername ?? ""
                // Availability is unknown here; a "disabled" reply hides the button.
                discoveredServer = DiscoveredServer(serverURL: serverURL, info: server, quickConnectEnabled: true)
                step = .signIn
        }
    }

    // MARK: - Derived state

    public var isServerLocked: Bool {
        guard case let .reauthenticate(_, _, _, _, locksServer) = configuration.mode else { return false }
        return locksServer
    }

    /// `true` while any sign-in attempt is running, so password sign-in and Quick Connect never overlap.
    public var isBusy: Bool { isAuthenticationPending || isQuickConnectActive }
    /// Work outside the Quick Connect sheet. Unlike Quick Connect, it cannot be abandoned by changing the server.
    var isAuthenticationPending: Bool { isConnecting || isSigningIn || isFinalizing }
    public var destinationPreview: URL? { JellyfinServerURL.previewDestination(for: trimmedServerInput) }
    /// The address being typed asks for plain HTTP.
    public var isDestinationUnencrypted: Bool { destinationPreview.map(Self.isUnencrypted) ?? false }
    /// The password and the access token would be readable on their way to `discoveredServer`.
    public var isServerUnencrypted: Bool { discoveredServer.map { Self.isUnencrypted($0.serverURL) } ?? false }
    public var hasInvalidServerInput: Bool { !trimmedServerInput.isEmpty && destinationPreview == nil }
    public var canContinue: Bool { destinationPreview != nil && !isBusy }
    /// Jellyfin accounts may have an empty password, so only the username is required.
    public var canSignIn: Bool { !trimmedUsername.isEmpty && discoveredServer != nil && !isBusy }

    public var isQuickConnectAvailable: Bool {
        (discoveredServer?.quickConnectEnabled ?? false) && !isQuickConnectRejected
    }

    private var trimmedServerInput: String { serverInput.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedUsername: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func isUnencrypted(_ url: URL) -> Bool {
        url.scheme?.lowercased() != "https"
    }

    // MARK: - Step 1

    @discardableResult
    public func connect() -> Task<Void, Never>? {
        guard step == .server, canContinue else { return nil }
        discardQuickConnect()
        connectGeneration += 1
        let generation = connectGeneration
        let input = trimmedServerInput
        isConnecting = true
        errorMessage = nil
        let task = Task { [provider] in
            do {
                let server = try await provider.discoverServer(rawInput: input)
                guard generation == connectGeneration else { return }
                discoveredServer = server
                isQuickConnectRejected = false
                step = .signIn
            } catch {
                guard generation == connectGeneration else { return }
                if !JellyfinLoginErrorText.isCancellation(error) {
                    report(JellyfinLoginErrorText.message(for: error, context: .discovery), at: .server)
                }
            }
            isConnecting = false
        }
        connectTask = task
        return task
    }

    /// Drops everything that belonged to the previous server, and abandons a pending Quick Connect
    /// so its late answers cannot sign in there.
    public func changeServer() {
        guard !isServerLocked, !isAuthenticationPending else { return }
        discardQuickConnect()
        username = ""
        password = ""
        errorMessage = nil
        expiredMessage = nil
        discoveredServer = nil
        step = .server
    }

    // MARK: - Step 2

    @discardableResult
    public func signIn() -> Task<Void, Never>? {
        guard step == .signIn, canSignIn, let server = discoveredServer else { return nil }
        signInGeneration += 1
        let generation = signInGeneration
        let name = trimmedUsername
        let secret = password
        isSigningIn = true
        errorMessage = nil
        let task = Task { [provider] in
            var context = JellyfinLoginErrorText.Context.password
            do {
                let session = try await provider.authenticate(
                    serverURL: server.serverURL,
                    serverInfo: server.info,
                    username: name,
                    password: secret,
                )
                guard generation == signInGeneration else { return }
                context = .completion
                try await finalize(session)
                guard generation == signInGeneration else { return }
                password = ""
            } catch {
                guard generation == signInGeneration else { return }
                if !JellyfinLoginErrorText.isCancellation(error) {
                    report(JellyfinLoginErrorText.message(for: error, context: context), at: .password)
                }
            }
            isSigningIn = false
        }
        signInTask = task
        return task
    }

    private func report(_ message: String, at field: JellyfinLoginField) {
        errorMessage = message
        lastFailure = JellyfinLoginFailure(number: (lastFailure?.number ?? 0) + 1, message: message, field: field)
    }

    /// The host's callback runs in a task of its own: cancelling the attempt that approved the login must not reach it.
    func finalize(_ session: AuthenticatedSession) async throws {
        isFinalizing = true
        defer { isFinalizing = false }
        try await Task { try await configuration.onAuthenticated(session) }.value
    }

    // MARK: - Cancellation

    /// Stops all pending work, for when the screen goes away. A running `onAuthenticated` is left alone.
    public func cancel() {
        guard !isFinalizing else { return }
        cancelConnect()
        signInGeneration += 1
        signInTask?.cancel()
        isSigningIn = false
        dismissQuickConnect()
        password = ""
    }

    private func cancelConnect() {
        connectGeneration += 1
        connectTask?.cancel()
        isConnecting = false
    }

    private func serverInputDidChange() {
        cancelConnect()
        errorMessage = nil
        if step == .server {
            discoveredServer = nil
        }
    }
}
