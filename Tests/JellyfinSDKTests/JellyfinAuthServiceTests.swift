import Foundation
@testable import JellyfinSDK
import JellyfinSDKTesting
import Testing

private let publicInfo = #"{"Id":"server-1","ServerName":"Home","Version":"10.11.0","StartupWizardCompleted":true}"#
private let login = #"{"User":{"Id":"u1","Name":"alice","PrimaryImageTag":"img"},"AccessToken":"new","ServerId":"server-1"}"#

struct JellyfinAuthServiceTests {
    private let test = TestDefaults()
    private let secrets = InMemorySecretStore()

    private func service(_ handler: @escaping StubJellyfinTransport.Handler) -> (JellyfinAuthService, StubJellyfinTransport) {
        let isolated = StubJellyfinTransport(handler: handler)
        let client = JellyfinClient(metadata: TestMetadata(), transport: StubJellyfinTransport { _ in .status(500) })
        let store = JellyfinCredentialStore(secrets: secrets, defaults: test.defaults)
        return (JellyfinAuthService(client: client, store: store, transport: isolated), isolated)
    }

    private func sentURLs(_ transport: StubJellyfinTransport) -> [String] {
        transport.requests.compactMap { $0.url?.absoluteString }
    }

    // MARK: - Discovery

    @Test func discoveryReadsInfoAndQuickConnect() async throws {
        let (service, transport) = service { $0.url?.path == "/QuickConnect/Enabled" ? .json("true") : .json(publicInfo) }
        let server = try await service.discoverServer(rawInput: "nas:8096/web/")
        #expect(server.serverURL == url("https://nas:8096"))
        #expect(server.info == PublicServerInfo(
            id: "server-1", serverName: "Home", version: "10.11.0", startupWizardCompleted: true,
        ))
        #expect(server.quickConnectEnabled)
        #expect(sentURLs(transport) == ["https://nas:8096/System/Info/Public", "https://nas:8096/QuickConnect/Enabled"])
    }

    @Test(arguments: [URLError.Code.secureConnectionFailed, .cannotConnectToHost, .timedOut])
    func unreachableHTTPSFallsBackToHTTPForLocalHosts(code: URLError.Code) async throws {
        let (service, _) = service { request in
            guard request.url?.scheme == "http" else { throw URLError(code) }
            return .json(publicInfo)
        }
        #expect(try await service.discoverServer(rawInput: "192.168.1.2:8096").serverURL == url("http://192.168.1.2:8096"))
    }

    @Test(arguments: ["jf.example.com", "https://nas:8096"])
    func otherAddressesNeverFallBack(input: String) async {
        let (service, transport) = service { _ in throw URLError(.secureConnectionFailed) }
        await #expect(throws: JellyfinAPIError.sslError) { try await service.discoverServer(rawInput: input) }
        #expect(transport.requests.count == 1)
        #expect(transport.requests.first?.url?.scheme == "https")
    }

    @Test(arguments: [StubResponse.status(500), .status(404), .status(401), .json("<html>")])
    func anAnswerNeverFallsBack(response: StubResponse) async {
        let (service, transport) = service { _ in response }
        await #expect(throws: JellyfinAPIError.self) { try await service.discoverServer(rawInput: "nas") }
        #expect(transport.requests.count == 1)
    }

    @Test func cancellationNeverFallsBack() async {
        let (service, transport) = service { _ in throw URLError(.cancelled) }
        await #expect(throws: CancellationError.self) { try await service.discoverServer(rawInput: "nas") }
        #expect(transport.requests.count == 1)
    }

    @Test func firstFailureIsReportedWhenNothingAnswers() async {
        let (service, transport) = service {
            throw URLError($0.url?.scheme == "https" ? .timedOut : .cannotConnectToHost)
        }
        await #expect(throws: JellyfinAPIError.timeout) { try await service.discoverServer(rawInput: "nas") }
        #expect(transport.requests.count == 2)
    }

    @Test(arguments: [StubResponse.json("false"), .status(404), .status(500), .json("{}")])
    func quickConnectIsOffWhenTheServerDoesNotConfirmIt(response: StubResponse) async throws {
        let (service, _) = service { $0.url?.path == "/QuickConnect/Enabled" ? response : .json(#"{"Id":"x"}"#) }
        let server = try await service.discoverServer(rawInput: "nas")
        #expect(!server.quickConnectEnabled)
        #expect(server.info.serverName == "Jellyfin")
    }

    // MARK: - Signing In

    @Test func passwordSignInStoresNothing() async throws {
        let (service, transport) = service { _ in .json(login) }
        try secrets.set("old", forKey: "unrelated")
        let session = try await service.authenticate(
            serverURL: url("https://a.example/jf"), serverInfo: .mock, username: "alice", password: "p\"w",
        )
        #expect(session.accessToken == "new")
        #expect(session.account == JellyfinAccount(
            serverURL: url("https://a.example/jf"), serverId: "server-1", serverName: "Mock Server", userId: "u1",
            username: "alice", primaryImageTag: "img",
        ))
        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://a.example/jf/Users/AuthenticateByName")
        let body = try JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data())
        #expect(body == ["Username": "alice", "Pw": "p\"w"])
        #expect(request.value(forHTTPHeaderField: "Authorization")?.contains("Token=") == false)
        #expect(secrets.values == ["unrelated": "old"])
        #expect(service.store.accounts().isEmpty && service.client.accessToken == nil)
    }

    @Test func wrongPasswordAndUnusableAnswer() async {
        let server = url("https://a.example")
        let (refused, _) = service { _ in .status(401) }
        await #expect(throws: JellyfinAPIError.unauthorized) {
            try await refused.authenticate(serverURL: server, serverInfo: nil, username: "a", password: "b")
        }
        let (blank, _) = service { _ in .json(#"{"User":{"Id":"u","Name":"n"},"AccessToken":""}"#) }
        await #expect(throws: JellyfinAPIError.decodingError(kind: "empty credentials")) {
            try await blank.authenticate(serverURL: server, serverInfo: nil, username: "a", password: "b")
        }
    }

    // MARK: - Quick Connect

    @Test func quickConnectInitiation() async throws {
        let (service, transport) = service { _ in .json(#"{"Authenticated":false,"Secret":"s+1","Code":"123456"}"#) }
        let session = try await service.initiateQuickConnect(serverURL: url("https://a.example"))
        #expect(session == QuickConnectSession(secret: "s+1", code: "123456", serverURL: url("https://a.example")))
        #expect(transport.requests.first?.httpMethod == "POST")
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Content-Type") == nil)
        #expect(try await service.pollQuickConnect(session, serverInfo: nil) == .pending)
        #expect(sentURLs(transport).last == "https://a.example/QuickConnect/Connect?secret=s%2B1")

        let (disabled, _) = self.service { _ in .status(401) }
        await #expect(throws: JellyfinAPIError.quickConnectDisabled) {
            try await disabled.initiateQuickConnect(serverURL: url("https://a.example"))
        }
    }

    @Test func approvedCodeSignsIn() async throws {
        let (service, transport) = service {
            $0.url?.path == "/QuickConnect/Connect"
                ? .json(#"{"Authenticated":true,"Secret":"s","Code":"1"}"#) : .json(login)
        }
        let pending = QuickConnectSession(secret: "s", code: "1", serverURL: url("https://a.example"))
        guard case let .authenticated(session) = try await service.pollQuickConnect(pending, serverInfo: .mock) else {
            Issue.record("Not authenticated")
            return
        }
        #expect(session.accessToken == "new" && session.serverInfo == .mock)
        #expect(transport.requests.last.flatMap(bodyText) == #"{"Secret":"s"}"#)
    }

    @Test(arguments: ["/QuickConnect/Connect", "/Users/AuthenticateWithQuickConnect"])
    func forgottenSecretIsExpired(path: String) async throws {
        let (service, _) = service {
            $0.url?.path == path ? .status(404) : .json(#"{"Authenticated":true,"Secret":"s","Code":"1"}"#)
        }
        let pending = QuickConnectSession(secret: "s", code: "1", serverURL: url("https://a.example"))
        #expect(try await service.pollQuickConnect(pending, serverInfo: nil) == .expired)
    }

    // MARK: - Active Account

    @Test func installRestoreAndSwitch() async throws {
        let (service, _) = service { _ in .status(500) }
        let (first, second) = (account("a"), account("b", server: "https://b.example"))
        try await service.install(AuthenticatedSession(account: first, accessToken: "ta"))
        try await service.install(AuthenticatedSession(account: second, accessToken: "tb"))
        #expect(service.client.accessToken == "tb" && service.client.serverURL == second.serverURL)

        try await service.switchAccount(to: first.accountKey)
        #expect(service.client.accessToken == "ta" && service.client.userId == "a")
        #expect(service.store.currentAccountKey == first.accountKey)

        let (relaunched, _) = self.service { _ in .status(500) }
        #expect(try await relaunched.restore() == first)
        #expect(relaunched.client.accessToken == "ta")
        await #expect(throws: JellyfinStorageError.accountNotFound) { try await service.switchAccount(to: "?") }
    }

    @Test func failedInstallChangesNothing() async throws {
        let (service, _) = service { _ in .status(500) }
        try await service.install(AuthenticatedSession(account: account("a"), accessToken: "ta"))
        secrets.faults.isLocked = true
        await #expect(throws: JellyfinStorageError.credentialsNotSaved) {
            try await service.install(AuthenticatedSession(account: account("b"), accessToken: "tb"))
        }
        #expect(service.client.accessToken == "ta")
        #expect(service.store.accounts() == [account("a")])
        await #expect(throws: InMemorySecretStore.Fault.self, "a locked device is not a sign-out") {
            try await service.restore()
        }
    }

    /// The token is gone from the device before the server hears of it, and a new login meanwhile survives.
    @Test func signOutErasesLocallyBeforeTheServerIsAsked() async throws {
        let key = "token:\(account("a").accountKey)"
        let (secrets, defaults) = (secrets, test.defaults)
        nonisolated(unsafe) let sharedDefaults = defaults
        let (service, transport) = service { _ in
            #expect(secrets.values[key] == nil)
            try JellyfinCredentialStore(secrets: secrets, defaults: sharedDefaults).save(account("a"), accessToken: "again")
            return .status(204)
        }
        try await service.install(AuthenticatedSession(account: account("a"), accessToken: "ta"))
        try await service.signOut(account("a"))
        let logout = try #require(transport.requests.first)
        #expect(logout.url?.path == "/Sessions/Logout" && logout.httpMethod == "POST")
        #expect(logout.value(forHTTPHeaderField: "Authorization")?.contains(#"Token="ta""#) == true)
        #expect(secrets.values[key] == "again")
        #expect(service.client.accessToken == nil)
    }

    @Test func signOutWorksOfflineAndLeavesOthersAlone() async throws {
        let (service, _) = service { _ in throw URLError(.notConnectedToInternet) }
        try await service.install(AuthenticatedSession(account: account("b"), accessToken: "tb"))
        try await service.install(AuthenticatedSession(account: account("a"), accessToken: "ta"))
        try await service.signOut(account("b"))
        #expect(service.client.accessToken == "ta")
        try await service.signOut(account("a"))
        #expect(service.client.accessToken == nil)
        #expect(secrets.values.isEmpty && service.store.accounts().isEmpty)
    }

    @Test func failedErasureKeepsTheAccountActive() async throws {
        let (service, transport) = service { _ in .status(204) }
        try await service.install(AuthenticatedSession(account: account("a"), accessToken: "ta"))
        secrets.faults.removals = ["token:\(account("a").accountKey)"]
        await #expect(throws: JellyfinStorageError.credentialsNotErased) { try await service.signOut(account("a")) }
        #expect(service.client.accessToken == "ta" && service.store.currentAccount() == account("a"))
        #expect(transport.requests.isEmpty)
        secrets.faults.removals = []
        try await service.signOut(account("a"))
        #expect(secrets.values.isEmpty)
    }

    @Test func profileRefreshUpdatesOnlyTheActiveAccount() async throws {
        let (service, _) = service { _ in .json(#"{"Id":"a","Name":"Renamed","PrimaryImageTag":"t2"}"#) }
        try await service.install(AuthenticatedSession(account: account("b"), accessToken: "tb"))
        try await service.install(AuthenticatedSession(account: account("a"), accessToken: "ta"))
        try await service.restore()
        await service.profileRefresh?.value
        #expect(service.store.account(forKey: account("a").accountKey)?.username == "Renamed")
        #expect(service.store.account(forKey: account("a").accountKey)?.primaryImageTag == "t2")

        try await service.switchAccount(to: account("b").accountKey)
        await service.profileRefresh?.value
        #expect(service.store.account(forKey: account("b").accountKey)?.username == "Name", "the answer is for another user")
    }

    @Test func storedSessionCheck() async throws {
        for (response, expected): (StubResponse, JellyfinStoredSessionStatus) in [
            (.json(#"{"Id":"A","Name":"n"}"#), .valid), (.json(#"{"Id":"z","Name":"n"}"#), .unauthorized),
            (.status(401), .unauthorized), (.status(403), .forbidden), (.status(404), .unauthorized),
            (.status(400), .unauthorized),
            (.status(500), .unreachable), (.json("?"), .unreachable),
        ] {
            let (service, _) = service { _ in response }
            try service.store.save(account("a"), accessToken: "ta")
            #expect(await service.validateStoredSession(of: account("a")) == expected)
        }
        let (service, _) = service { _ in .status(500) }
        #expect(await service.validateStoredSession(of: account("unknown")) == .unauthorized)
    }
}
