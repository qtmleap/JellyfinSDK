import Foundation

/// Result of checking a stored login with its server.
public enum JellyfinStoredSessionStatus: Sendable, Equatable {
    case valid
    /// The server refused the token, or no token is stored.
    case unauthorized
    /// The token is valid, but the user may not connect now or from here (parental schedule, no remote access). Keep the
    /// login and try again later.
    case forbidden
    /// The server could not be asked. Says nothing about the token.
    case unreachable
}

/// Signs in and out, and keeps the stored accounts and a `JellyfinClient` in step.
///
/// The `JellyfinAuthProvider` methods only talk to the server. A login becomes stored and active with `install(_:)`.
public actor JellyfinAuthService: JellyfinAuthProvider {
    public nonisolated let client: JellyfinClient
    public nonisolated let store: JellyfinCredentialStore
    /// Whether signing in may use plain HTTP. Accounts that are already stored keep working either way.
    public nonisolated let insecureConnectionPolicy: JellyfinInsecureConnectionPolicy
    private let transport: any JellyfinTransport

    /// Grows with every change of the active account, so that a profile refresh started before it is dropped.
    private var selectionGeneration = 0
    private(set) var profileRefresh: Task<Void, Never>?

    /// - Parameters:
    ///   - insecureConnectionPolicy: Whether discovery and sign-in may use plain HTTP.
    ///   - transport: For the requests outside of the client's session. It must not share cookies or a cache with the
    ///     client's transport.
    public init(
        client: JellyfinClient,
        store: JellyfinCredentialStore,
        insecureConnectionPolicy: JellyfinInsecureConnectionPolicy = .allowed,
        transport: any JellyfinTransport = AlamofireJellyfinTransport(
            configuration: AlamofireJellyfinTransport.isolatedConfiguration(),
        ),
    ) {
        self.client = client
        self.store = store
        self.insecureConnectionPolicy = insecureConnectionPolicy
        self.transport = transport
    }

    private func snapshot(_ serverURL: URL, accessToken: String? = nil) -> JellyfinSnapshotRequest {
        JellyfinSnapshotRequest(
            serverURL: serverURL,
            accessToken: accessToken,
            metadata: client.metadata,
            transport: transport,
        )
    }

    // MARK: - Discovery

    public func discoverServer(rawInput: String) async throws -> DiscoveredServer {
        let candidates = try JellyfinServerURL.candidateURLs(for: rawInput)
        var firstFailure: JellyfinAPIError?
        for url in candidates where insecureConnectionPolicy.permits(url) {
            do {
                let (serverURL, info) = try await publicInfo(at: url)
                return try await DiscoveredServer(
                    serverURL: serverURL,
                    info: info,
                    quickConnectEnabled: isQuickConnectEnabled(serverURL: serverURL),
                )
            } catch let error as JellyfinAPIError where error.isConnectionFailure {
                // Only an address that does not answer justifies the next one, which may be unencrypted. A refused
                // certificate is an answer, possibly from somebody who waits for the password in plain text.
                firstFailure = firstFailure ?? error
            }
        }
        throw firstFailure ?? .insecureConnectionBlocked
    }

    /// Follows a plain HTTP server that redirects to HTTPS on the same host, and returns the address it moved to. The
    /// transport refuses that redirect like any other that leaves the server.
    private func publicInfo(at url: URL) async throws -> (serverURL: URL, info: PublicServerInfo) {
        let request = JellyfinAuthRequests.PublicInfo()
        let (data, response) = try await snapshot(url).answer(to: request)
        if let secureURL = JellyfinHTTPSUpgrade.serverURL(from: url, endpoint: request.path, response: response) {
            return try await (secureURL, snapshot(secureURL).send(request).domain())
        }
        return try (url, transport.value(of: request, data: data, response: response).domain())
    }

    /// Asked before anything secret is sent. Discovery already skips what is not permitted, but the caller may not have
    /// used it.
    private func requirePermission(for serverURL: URL) throws {
        guard insecureConnectionPolicy.permits(serverURL) else { throw JellyfinAPIError.insecureConnectionBlocked }
    }

    /// `false` when the server does not say; signing in with a password works all the same.
    private func isQuickConnectEnabled(serverURL: URL) async throws -> Bool {
        do {
            let answer = try await snapshot(serverURL).send(JellyfinAuthRequests.QuickConnectEnabled())
            return String(bytes: answer, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true"
        } catch is JellyfinAPIError {
            return false
        }
    }

    // MARK: - Signing In

    public func authenticate(
        serverURL: URL,
        serverInfo: PublicServerInfo?,
        username: String,
        password: String,
    ) async throws -> AuthenticatedSession {
        try requirePermission(for: serverURL)
        let request = JellyfinAuthRequests.AuthenticateByName(
            payload: .init(username: username, password: password),
        )
        return try await snapshot(serverURL).send(request)
            .session(serverURL: serverURL, serverInfo: serverInfo, username: username)
    }

    public func initiateQuickConnect(serverURL: URL) async throws -> QuickConnectSession {
        try requirePermission(for: serverURL)
        do {
            return try await snapshot(serverURL).send(JellyfinAuthRequests.InitiateQuickConnect())
                .session(serverURL: serverURL)
        } catch JellyfinAPIError.unauthorized {
            throw JellyfinAPIError.quickConnectDisabled
        }
    }

    public func pollQuickConnect(
        _ session: QuickConnectSession,
        serverInfo: PublicServerInfo?,
    ) async throws -> QuickConnectPollStatus {
        try requirePermission(for: session.serverURL)
        let snapshot = snapshot(session.serverURL)
        do {
            let status = try await snapshot.send(JellyfinAuthRequests.PollQuickConnect(secret: session.secret))
            guard status.authenticated == true else { return .pending }
            let secret = status.secret.nonEmpty ?? session.secret
            let request = JellyfinAuthRequests.AuthenticateWithQuickConnect(payload: .init(secret: secret))
            let result = try await snapshot.send(request)
            return try .authenticated(result.session(serverURL: session.serverURL, serverInfo: serverInfo))
        } catch JellyfinAPIError.notFound {
            // The server forgets a secret when it expires, which can also happen between the two requests.
            return .expired
        } catch JellyfinAPIError.unauthorized {
            throw JellyfinAPIError.quickConnectDisabled
        }
    }

    // MARK: - Active Account

    /// Stores a login and makes it the active one. Changes nothing when it cannot be stored.
    public func install(_ session: AuthenticatedSession) throws {
        try Task.checkCancellation()
        try store.save(session.account, accessToken: session.accessToken)
        select(session.account, accessToken: session.accessToken)
    }

    /// Activates the account that was active at the last launch.
    /// - Returns: `nil` when signed out.
    /// - Throws: A Keychain error, for example while the device is locked. The user is still signed in then: try again
    ///   later instead of showing the login screen.
    @discardableResult
    public func restore() throws -> JellyfinAccount? {
        guard let account = store.currentAccount(), let token = try store.accessToken(for: account) else { return nil }
        select(account, accessToken: token)
        startProfileRefresh(of: account, accessToken: token)
        return account
    }

    /// Makes a stored account the active one.
    /// - Throws: `JellyfinStorageError.accountNotFound`, or `JellyfinAPIError.unauthorized` when its token is missing.
    public func switchAccount(to accountKey: String) throws {
        try Task.checkCancellation()
        guard let account = store.account(forKey: accountKey) else { throw JellyfinStorageError.accountNotFound }
        guard let token = try store.accessToken(for: account) else { throw JellyfinAPIError.unauthorized }
        select(account, accessToken: token)
        startProfileRefresh(of: account, accessToken: token)
    }

    /// Erases the account and its token from this device, then ends its session on the server if that can be reached.
    ///
    /// The local part is complete before the first suspension, so signing in again meanwhile is safe. The client is only
    /// signed out when it uses this very account: which account the store calls the current one does not matter, because
    /// other clients may share that store.
    /// - Throws: `JellyfinStorageError.credentialsNotErased` when the token may still be in the Keychain. The account then
    ///   stays stored and active; call this again.
    public func signOut(_ account: JellyfinAccount) async throws {
        let session = client.session
        let token = try store.remove(account)
        if session.belongs(to: account, accessToken: token), client.deactivate(session) {
            endSelection()
        }
        guard let token else { return }
        _ = try? await snapshot(account.serverURL, accessToken: token).send(JellyfinAuthRequests.Logout())
    }

    private func select(_ account: JellyfinAccount, accessToken: String) {
        endSelection()
        store.setCurrent(account)
        client.activate(account, accessToken: accessToken)
    }

    private func endSelection() {
        selectionGeneration += 1
        profileRefresh?.cancel()
        profileRefresh = nil
    }

    // MARK: - Checking Accounts

    /// Asks the server whether the stored token of `account` still belongs to its user. Check for cancellation afterwards: a
    /// cancelled check returns `.unreachable`.
    public func validateStoredSession(of account: JellyfinAccount) async -> JellyfinStoredSessionStatus {
        do {
            guard let token = try store.accessToken(for: account) else { return .unauthorized }
            let user = try await fetchUser(of: account, accessToken: token)
            return user.id.caseInsensitiveCompare(account.userId) == .orderedSame ? .valid : .unauthorized
        } catch JellyfinAPIError.unauthorized, JellyfinAPIError.notFound, JellyfinAPIError.httpError(statusCode: 400) {
            // `/Users/Me` answers 400 when the token does not lead to a user.
            return .unauthorized
        } catch JellyfinAPIError.forbidden {
            return .forbidden
        } catch {
            return .unreachable
        }
    }

    private func fetchUser(of account: JellyfinAccount, accessToken: String) async throws -> JellyfinUser {
        try await snapshot(account.serverURL, accessToken: accessToken)
            .send(JellyfinAuthRequests.CurrentUser()).domain(fallbackName: account.username)
    }

    /// Keeps the stored name and avatar up to date, and asks for the server's identity when a migrated account lacks it.
    private func startProfileRefresh(of account: JellyfinAccount, accessToken: String) {
        let generation = selectionGeneration
        profileRefresh = Task {
            guard let user = try? await fetchUser(of: account, accessToken: accessToken) else { return }
            var serverInfo: PublicServerInfo?
            if account.serverId == nil {
                serverInfo = try? await snapshot(account.serverURL).send(JellyfinAuthRequests.PublicInfo()).domain()
            }
            guard !Task.isCancelled, generation == selectionGeneration else { return }
            store.updateProfile(of: account, with: user, serverInfo: serverInfo)
        }
    }
}
