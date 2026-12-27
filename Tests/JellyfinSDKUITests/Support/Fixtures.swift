import Foundation
import JellyfinSDK
@testable import JellyfinSDKUI

enum Fixtures {
    static let serverURL = URL(string: "https://jellyfin.example.com") ?? URL(filePath: "/")

    static func info() -> PublicServerInfo {
        PublicServerInfo(id: "server-1", serverName: "Home")
    }

    static func server(quickConnectEnabled: Bool = true) -> DiscoveredServer {
        DiscoveredServer(serverURL: serverURL, info: info(), quickConnectEnabled: quickConnectEnabled)
    }

    static func session() -> AuthenticatedSession {
        let account = JellyfinAccount(
            serverURL: serverURL,
            serverId: "server-1",
            serverName: "Home",
            userId: "user-1",
            username: "alice",
        )
        return AuthenticatedSession(account: account, accessToken: "token", serverInfo: info())
    }
}

/// Records what reaches the host app.
@MainActor
final class HostRecorder {
    private(set) var sessionCount = 0
    /// Callbacks that got past their cancellation check.
    private(set) var completedCount = 0
    private(set) var copied: [String] = []
    var error: (any Error)?
    var gate: Gate?
    private(set) var wasCancelledWhileHandling = false

    func handle() async throws {
        sessionCount += 1
        await gate?.pass()
        wasCancelledWhileHandling = Task.isCancelled
        // Like `JellyfinAuthService.install(_:)`, which refuses to store a login in a cancelled task.
        try Task.checkCancellation()
        if let error {
            throw error
        }
        completedCount += 1
    }

    func copy(_ string: String) {
        copied.append(string)
    }
}

/// A model wired to a stub provider, with time that never actually passes.
@MainActor
struct Harness {
    /// Differs from the poll interval so a fake `sleep` can tell the two apart.
    static let toastDuration: Duration = .seconds(1)

    let provider = StubAuthProvider()
    let host = HostRecorder()
    let model: JellyfinLoginModel

    init(
        mode: JellyfinLoginConfiguration.Mode = .standard(),
        maxPolls: Int = 5,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in try Task.checkCancellation() },
    ) {
        let host = host
        let configuration = JellyfinLoginConfiguration(appName: "Test", mode: mode) { _ in
            try await host.handle()
        }
        model = JellyfinLoginModel(
            configuration: configuration,
            provider: provider,
            maxPolls: maxPolls,
            toastDuration: Harness.toastDuration,
            sleep: sleep,
            writeClipboard: { host.copy($0) },
        )
    }

    /// Advances to the credentials step.
    func connect() async {
        model.serverInput = "jellyfin.example.com"
        await model.connect()?.value
    }
}
