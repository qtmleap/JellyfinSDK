import Foundation
import JellyfinSDK

/// Scripted provider. Each queue is consumed in order and its last element repeats.
actor StubAuthProvider: JellyfinAuthProvider {
    struct Credentials: Equatable {
        let username: String
        let password: String
    }

    private var discoveries: [Result<DiscoveredServer, any Error>] = [.success(Fixtures.server())]
    private var authentications: [Result<AuthenticatedSession, any Error>] = [.success(Fixtures.session())]
    private var initiations: [Result<String, any Error>] = [.success("123456")]
    private var polls: [Result<QuickConnectPollStatus, any Error>] = [.success(.pending)]
    private var discoveryGate: Gate?
    private var authenticationGate: Gate?
    private var initiationGates: [Int: Gate] = [:]
    private var pollGates: [String: Gate] = [:]

    private(set) var discoveredInputs: [String] = []
    private(set) var credentials: [Credentials] = []
    private(set) var initiateCount = 0
    private(set) var pollCount = 0

    func script(discoveries: [Result<DiscoveredServer, any Error>]) {
        self.discoveries = discoveries
    }

    func script(authentications: [Result<AuthenticatedSession, any Error>]) {
        self.authentications = authentications
    }

    func script(initiations: [Result<String, any Error>]) {
        self.initiations = initiations
    }

    func script(polls: [Result<QuickConnectPollStatus, any Error>]) {
        self.polls = polls
    }

    func hold(discovery: Gate) {
        discoveryGate = discovery
    }

    func hold(authentication: Gate) {
        authenticationGate = authentication
    }

    /// Parks the `number`th code request, counting from 1.
    func hold(initiation number: Int, at gate: Gate) {
        initiationGates[number] = gate
    }

    /// Parks the polls of one code. `secret-1` belongs to the first code request.
    func hold(pollsOf secret: String, at gate: Gate) {
        pollGates[secret] = gate
    }

    func discoverServer(rawInput: String) async throws -> DiscoveredServer {
        discoveredInputs.append(rawInput)
        await discoveryGate?.pass()
        return try Self.next(&discoveries).get()
    }

    func authenticate(
        serverURL: URL,
        serverInfo: PublicServerInfo?,
        username: String,
        password: String,
    ) async throws -> AuthenticatedSession {
        credentials.append(Credentials(username: username, password: password))
        await authenticationGate?.pass()
        return try Self.next(&authentications).get()
    }

    func initiateQuickConnect(serverURL: URL) async throws -> QuickConnectSession {
        initiateCount += 1
        let number = initiateCount
        // Taken before suspending, so a later request cannot receive this answer.
        let outcome = Self.next(&initiations)
        await initiationGates[number]?.pass()
        return try QuickConnectSession(secret: "secret-\(number)", code: outcome.get(), serverURL: serverURL)
    }

    func pollQuickConnect(
        _ session: QuickConnectSession,
        serverInfo: PublicServerInfo?,
    ) async throws -> QuickConnectPollStatus {
        pollCount += 1
        let outcome = Self.next(&polls)
        await pollGates[session.secret]?.pass()
        return try outcome.get()
    }

    private static func next<Value>(_ queue: inout [Value]) -> Value {
        queue.count > 1 ? queue.removeFirst() : queue[0]
    }
}
