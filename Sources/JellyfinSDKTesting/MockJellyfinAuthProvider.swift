import Foundation
import JellyfinSDK
import os

/// A server that accepts everything, until a handler says otherwise.
public final class MockJellyfinAuthProvider: JellyfinAuthProvider {
    public enum Call: Sendable, Equatable {
        case discoverServer(rawInput: String)
        case authenticate(serverURL: URL, username: String, password: String)
        case initiateQuickConnect(serverURL: URL)
        case pollQuickConnect(secret: String)
    }

    public struct Handlers: Sendable {
        public var discoverServer: @Sendable (_ rawInput: String) async throws -> DiscoveredServer
        public var authenticate: @Sendable (
            _ serverURL: URL, _ serverInfo: PublicServerInfo?, _ username: String, _ password: String
        ) async throws -> AuthenticatedSession
        public var initiateQuickConnect: @Sendable (_ serverURL: URL) async throws -> QuickConnectSession
        public var pollQuickConnect: @Sendable (
            _ session: QuickConnectSession, _ serverInfo: PublicServerInfo?
        ) async throws -> QuickConnectPollStatus
    }

    private struct State {
        var handlers: Handlers
        var calls: [Call] = []
    }

    private let state: OSAllocatedUnfairLock<State>

    public init(quickConnect: MockQuickConnect = MockQuickConnect()) {
        state = OSAllocatedUnfairLock(initialState: State(handlers: Handlers(
            discoverServer: { rawInput in
                guard let url = try JellyfinServerURL.candidateURLs(for: rawInput).first else {
                    throw JellyfinAPIError.invalidServerURL
                }
                return DiscoveredServer(serverURL: url, info: .mock, quickConnectEnabled: true)
            },
            authenticate: { serverURL, serverInfo, username, _ in
                .mock(serverURL: serverURL, username: username, serverInfo: serverInfo)
            },
            initiateQuickConnect: { try quickConnect.initiate(serverURL: $0) },
            pollQuickConnect: { try quickConnect.poll($0, serverInfo: $1) },
        )))
    }

    /// Replace single handlers to script failures or delays.
    public var handlers: Handlers {
        get { state.withLock { $0.handlers } }
        set { state.withLock { $0.handlers = newValue } }
    }

    public var calls: [Call] {
        state.withLock { $0.calls }
    }

    private func record(_ call: Call) -> Handlers {
        state.withLock {
            $0.calls.append(call)
            return $0.handlers
        }
    }

    public func discoverServer(rawInput: String) async throws -> DiscoveredServer {
        try await record(.discoverServer(rawInput: rawInput)).discoverServer(rawInput)
    }

    public func authenticate(
        serverURL: URL,
        serverInfo: PublicServerInfo?,
        username: String,
        password: String,
    ) async throws -> AuthenticatedSession {
        try await record(.authenticate(serverURL: serverURL, username: username, password: password))
            .authenticate(serverURL, serverInfo, username, password)
    }

    public func initiateQuickConnect(serverURL: URL) async throws -> QuickConnectSession {
        try await record(.initiateQuickConnect(serverURL: serverURL)).initiateQuickConnect(serverURL)
    }

    public func pollQuickConnect(
        _ session: QuickConnectSession,
        serverInfo: PublicServerInfo?,
    ) async throws -> QuickConnectPollStatus {
        try await record(.pollQuickConnect(secret: session.secret)).pollQuickConnect(session, serverInfo)
    }
}

public extension PublicServerInfo {
    static let mock = PublicServerInfo(
        id: "mock-server", serverName: "Mock Server", version: "10.11.0", startupWizardCompleted: true,
    )
}

public extension AuthenticatedSession {
    static func mock(
        serverURL: URL,
        username: String = "alice",
        accessToken: String = "mock-token",
        serverInfo: PublicServerInfo? = .mock,
    ) -> AuthenticatedSession {
        let account = JellyfinAccount(
            serverURL: serverURL,
            serverId: serverInfo?.id,
            serverName: serverInfo?.serverName,
            userId: "mock-user-\(username)",
            username: username,
        )
        return AuthenticatedSession(account: account, accessToken: accessToken, serverInfo: serverInfo)
    }
}
