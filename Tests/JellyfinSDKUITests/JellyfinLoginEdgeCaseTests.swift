import Foundation
import JellyfinSDK
@testable import JellyfinSDKUI
import Testing

private struct DescribedFailure: LocalizedError {
    var errorDescription: String? { "Keychain is full" }
}

private struct OpaqueFailure: Error {}

/// What the host app throws from `onAuthenticated`, and the catalog key the user should see.
private enum HostThrow: CaseIterable {
    case unauthorized, notSaved, cancellation, apiCancellation, described, opaque

    var error: any Error {
        switch self {
            case .unauthorized: JellyfinAPIError.unauthorized
            case .notSaved: JellyfinStorageError.credentialsNotSaved
            case .cancellation: CancellationError()
            case .apiCancellation: JellyfinAPIError.cancelled
            case .described: DescribedFailure()
            case .opaque: OpaqueFailure()
        }
    }

    /// `nil` means silence.
    var message: String? {
        switch self {
            // Not `error.credentials`: the password was already accepted by the time the host runs.
            case .unauthorized: JellyfinStrings.string("error.unauthorized")
            case .notSaved: JellyfinStrings.string("error.storage.notSaved")
            case .cancellation, .apiCancellation: nil
            case .described: "Keychain is full"
            case .opaque: JellyfinStrings.string("error.unknown")
        }
    }
}

private func reauthentication(message: String?, locksServer: Bool) -> JellyfinLoginConfiguration.Mode {
    .reauthenticate(
        server: Fixtures.info(),
        serverURL: Fixtures.serverURL,
        username: "bob",
        expiredMessage: message,
        locksServer: locksServer,
    )
}

// MARK: - Re-authentication

@MainActor
struct JellyfinReauthenticationMatrixTests {
    @Test(arguments: [true, false], ["Session expired", nil])
    func lockingAndExpiryMessage(locksServer: Bool, message: String?) async {
        let harness = Harness(mode: reauthentication(message: message, locksServer: locksServer))
        #expect(harness.model.username == "bob")
        #expect(harness.model.expiredMessage == message)
        #expect(harness.model.isServerLocked == locksServer)

        harness.model.changeServer()

        #expect(harness.model.step == (locksServer ? .signIn : .server))
        #expect(harness.model.discoveredServer == (locksServer ? Fixtures.server() : nil))
        #expect(harness.model.serverInput == Fixtures.serverURL.absoluteString)
        // The account and the reason for being here belong to the server that was left.
        #expect(harness.model.username == (locksServer ? "bob" : ""))
        #expect(harness.model.expiredMessage == (locksServer ? message : nil))
        #expect(await harness.provider.discoveredInputs.isEmpty)
    }

    @Test func aLockedServerCannotBeRediscovered() {
        let harness = Harness(mode: reauthentication(message: nil, locksServer: true))
        harness.model.changeServer()
        #expect(harness.model.connect() == nil)
    }

    @Test func thePrefilledUsernameIsWhatSignsIn() async {
        let harness = Harness(mode: reauthentication(message: "Expired", locksServer: true))
        harness.model.password = "pw"
        await harness.model.signIn()?.value

        #expect(await harness.provider.credentials == [.init(username: "bob", password: "pw")])
        #expect(harness.host.sessionCount == 1)
    }

    @Test func standardModeHasNoExpiryMessageAndNoLock() {
        let harness = Harness(mode: .standard(initialServerURL: Fixtures.serverURL))
        #expect(harness.model.expiredMessage == nil)
        #expect(!harness.model.isServerLocked)
        #expect(harness.model.username.isEmpty)
        #expect(harness.model.step == .server)
        #expect(harness.model.serverInput == Fixtures.serverURL.absoluteString)
    }
}

// MARK: - Editing during discovery

@MainActor
struct JellyfinStaleDiscoveryTests {
    private nonisolated static let outcomes: [Result<DiscoveredServer, any Error>] = [
        .success(Fixtures.server()),
        .failure(JellyfinAPIError.timeout),
    ]

    @Test(arguments: outcomes, [["new.example.com"], ["new.example.com", "old.example.com"]])
    func anEditedAddressDiscardsTheAnswer(
        outcome: Result<DiscoveredServer, any Error>,
        edits: [String],
    ) async {
        let harness = Harness()
        let gate = Gate()
        await harness.provider.script(discoveries: [outcome, .success(Fixtures.server())])
        await harness.provider.hold(discovery: gate)
        harness.model.serverInput = "old.example.com"
        let stale = harness.model.connect()
        await gate.waitForArrival()

        for edit in edits {
            harness.model.serverInput = edit
        }
        #expect(!harness.model.isConnecting)
        #expect(harness.model.canContinue)
        await gate.open()
        await stale?.value

        #expect(harness.model.step == .server)
        #expect(harness.model.discoveredServer == nil)
        #expect(harness.model.errorMessage == nil)
        #expect(!harness.model.isConnecting)

        await harness.model.connect()?.value
        #expect(harness.model.step == .signIn)
        #expect(await harness.provider.discoveredInputs == ["old.example.com", edits.last])
    }
}

// MARK: - Double invocation

@MainActor
struct JellyfinDoubleInvocationTests {
    @Test func connectRunsOnce() async {
        let harness = Harness()
        let gate = Gate()
        await harness.provider.hold(discovery: gate)
        harness.model.serverInput = "jellyfin.example.com"

        let first = harness.model.connect()
        #expect(first != nil)
        #expect(harness.model.connect() == nil)
        await gate.waitForArrival()
        #expect(harness.model.connect() == nil)

        await gate.open()
        await first?.value
        #expect(await harness.provider.discoveredInputs.count == 1)
    }

    @Test func signInRunsOnce() async {
        let harness = Harness()
        let gate = Gate()
        await harness.provider.hold(authentication: gate)
        await harness.connect()
        harness.model.username = "alice"

        let first = harness.model.signIn()
        #expect(first != nil)
        #expect(harness.model.signIn() == nil)
        await gate.waitForArrival()
        #expect(harness.model.signIn() == nil)

        await gate.open()
        await first?.value
        #expect(await harness.provider.credentials.count == 1)
        #expect(harness.host.sessionCount == 1)
    }

    @Test func quickConnectStartsOnce() async {
        let harness = Harness()
        let gate = Gate()
        await harness.provider.script(polls: [.success(.authenticated(Fixtures.session()))])
        await harness.provider.hold(initiation: 1, at: gate)
        await harness.connect()

        let first = harness.model.startQuickConnect()
        #expect(first != nil)
        #expect(harness.model.startQuickConnect() == nil)
        #expect(harness.model.retryQuickConnect() == nil)
        await gate.waitForArrival()
        #expect(harness.model.startQuickConnect() == nil)

        await gate.open()
        await first?.value
        #expect(await harness.provider.initiateCount == 1)
        #expect(harness.host.sessionCount == 1)
    }
}

// MARK: - Failures from the host app

@MainActor
struct JellyfinHostFailureMatrixTests {
    /// The host is mid-flight: nothing may take the screen away from it.
    private func expectLockedDown(_ harness: Harness) {
        #expect(harness.model.isFinalizing)
        #expect(harness.model.isBusy)
        harness.model.changeServer()
        harness.model.cancel()
        harness.model.dismissQuickConnect()
        #expect(harness.model.step == .signIn)
        #expect(harness.model.isFinalizing)
    }

    @Test(arguments: HostThrow.allCases)
    private func passwordSignInRecovers(failure: HostThrow) async {
        let harness = Harness()
        let gate = Gate()
        harness.host.gate = gate
        harness.host.error = failure.error
        await harness.connect()
        harness.model.username = "alice"
        harness.model.password = "pw"
        let task = harness.model.signIn()
        await gate.waitForArrival()
        expectLockedDown(harness)

        await gate.open()
        await task?.value

        #expect(harness.model.errorMessage == failure.message)
        #expect(!harness.model.isFinalizing)
        #expect(!harness.model.isSigningIn)
        #expect(!harness.model.isBusy)
        #expect(harness.model.password == "pw")
        #expect(harness.model.canSignIn)
        #expect(!harness.host.wasCancelledWhileHandling)

        harness.host.error = nil
        await harness.model.signIn()?.value
        #expect(harness.host.sessionCount == 2)
        #expect(harness.model.errorMessage == nil)
        #expect(harness.model.password.isEmpty)
    }

    @Test(arguments: HostThrow.allCases)
    private func quickConnectRecovers(failure: HostThrow) async {
        let harness = Harness()
        let gate = Gate()
        harness.host.gate = gate
        harness.host.error = failure.error
        await harness.provider.script(polls: [.success(.authenticated(Fixtures.session()))])
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await gate.waitForArrival()
        expectLockedDown(harness)
        #expect(harness.model.quickConnect?.phase == .finalizing)

        await gate.open()
        await task?.value

        #expect(!harness.model.isFinalizing)
        #expect(!harness.model.isBusy)
        #expect(harness.model.errorMessage == nil)
        if let message = failure.message {
            #expect(harness.model.quickConnect?.phase == .failed(message: message))
            harness.model.dismissQuickConnect()
        }
        // Cancellation closes the sheet on its own.
        #expect(harness.model.quickConnect == nil)

        harness.host.error = nil
        await harness.model.startQuickConnect()?.value
        #expect(harness.host.sessionCount == 2)
    }
}

// MARK: - Quick Connect polling

/// Gives every toast its own gate, so the timers can be released one at a time.
private actor ToastTimers {
    let gates = [Gate(), Gate()]
    private var started = 0

    func sleep() async {
        let gate = gates[min(started, gates.count - 1)]
        started += 1
        await gate.pass()
    }
}

@MainActor
struct JellyfinPollingResilienceTests {
    private static let approved = Result<QuickConnectPollStatus, any Error>
        .success(.authenticated(Fixtures.session()))

    /// Three in a row is the most that is tolerated, and an answer in between starts the count again.
    @Test(arguments: [JellyfinAPIError.serviceUnavailable(retryAfter: nil), .networkUnavailable, .timeout])
    func transientFailuresArePolledThrough(error: JellyfinAPIError) async {
        let harness = Harness(maxPolls: 10)
        let burst = [Result<QuickConnectPollStatus, any Error>](repeating: .failure(error), count: 3)
        await harness.provider.script(polls: burst + [.success(.pending)] + burst + [Self.approved])
        await harness.connect()
        await harness.model.startQuickConnect()?.value

        #expect(harness.host.sessionCount == 1)
        #expect(harness.model.quickConnect == nil)
        #expect(await harness.provider.pollCount == 8)
    }

    /// The catalog key is what the user should see; `nil` means that the code has expired.
    @Test(arguments: [
        (JellyfinAPIError.notFound, nil), (.unauthorized, "error.unauthorized"),
        (.endpointObsolete, "error.endpointObsolete"), (.quickConnectDisabled, "error.quickConnectDisabled"),
    ] as [(JellyfinAPIError, String?)])
    func aTerminalAnswerStopsPollingAtOnce(error: JellyfinAPIError, key: String?) async throws {
        let harness = Harness()
        await harness.provider.script(polls: [.failure(error), Self.approved])
        await harness.connect()
        await harness.model.startQuickConnect()?.value

        let message = key.map { JellyfinStrings.string(String.LocalizationValue($0)) }
        #expect(harness.model.quickConnect?.phase == message.map { .failed(message: $0) } ?? .expired)
        if let key, let message {
            // Command line builds do not compile the catalog, so the lookup may return the key.
            #expect(try [key, #require(Catalog.translations(of: key)["en"])].contains(message))
        }
        #expect(await harness.provider.pollCount == 1)
        #expect(harness.host.sessionCount == 0)

        let isDisabled = error == .quickConnectDisabled
        #expect(harness.model.isQuickConnectAvailable == !isDisabled)
        let retry = harness.model.retryQuickConnect()
        #expect((retry == nil) == isDisabled)
        await retry?.value
        #expect(harness.host.sessionCount == (isDisabled ? 0 : 1))
    }

    @Test func hittingThePollLimitExpiresAndRetriesInPlace() async {
        let harness = Harness(maxPolls: 3)
        let pending = [Result<QuickConnectPollStatus, any Error>](repeating: .success(.pending), count: 3)
        await harness.provider.script(polls: pending + [Self.approved])
        await harness.connect()
        await harness.model.startQuickConnect()?.value
        #expect(harness.model.quickConnect?.phase == .expired)
        #expect(await harness.provider.pollCount == 3)

        let retry = harness.model.retryQuickConnect()
        #expect(harness.model.quickConnect == JellyfinQuickConnectState(phase: .requesting))
        #expect(harness.model.isQuickConnectPresented)
        await retry?.value

        #expect(harness.host.sessionCount == 1)
        #expect(await harness.provider.initiateCount == 2)
    }

    @Test func aSecondCopyRestartsTheToast() async {
        let poll = Gate()
        let timers = ToastTimers()
        let toastDuration = Harness.toastDuration
        let harness = Harness { duration in
            if duration == toastDuration {
                await timers.sleep()
            } else {
                await poll.pass()
            }
        }
        #expect(harness.model.copyCode() == nil)
        await harness.connect()
        let task = harness.model.startQuickConnect()
        await poll.waitForArrival()

        let first = harness.model.copyCode()
        await timers.gates[0].waitForArrival()
        let second = harness.model.copyCode()
        await timers.gates[1].waitForArrival()
        #expect(harness.host.copied == ["123456", "123456"])

        // The first timer running out must not hide the second toast.
        await timers.gates[0].open()
        await first?.value
        #expect(harness.model.toastMessage == JellyfinStrings.string("quickConnect.copied"))

        await timers.gates[1].open()
        await second?.value
        #expect(harness.model.toastMessage == nil)

        harness.model.dismissQuickConnect()
        await poll.open()
        await task?.value
    }
}
