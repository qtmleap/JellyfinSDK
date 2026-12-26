import Foundation
@testable import JellyfinSDK
import JellyfinSDKTesting
import Testing

/// What the sign-in endpoints of Jellyfin 10.9 to 10.12 send and expect.
struct WireAuthTests {
    private let test = TestDefaults()
    private let secrets = InMemorySecretStore()
    private let server = url("https://a.example")

    private func service(_ handler: @escaping StubJellyfinTransport.Handler) -> (JellyfinAuthService, StubJellyfinTransport) {
        let isolated = StubJellyfinTransport(handler: handler)
        let client = JellyfinClient(metadata: TestMetadata(), transport: StubJellyfinTransport { _ in .status(500) })
        let store = JellyfinCredentialStore(secrets: secrets, defaults: test.defaults)
        return (JellyfinAuthService(client: client, store: store, transport: isolated), isolated)
    }

    // MARK: - Discovery

    @Test func productNameIsRead() async throws {
        let (service, _) = service { _ in .json(#"{"Id":"x","ProductName":"Jellyfin Server"}"#) }
        #expect(try await service.discoverServer(rawInput: "nas").info.productName == "Jellyfin Server")
        #expect(PublicServerInfo(id: "x", serverName: "n").productName == nil)
    }

    @Test(arguments: [#"{"Id":"","ServerName":"n"}"#, #"{"Id":null}"#, "{}"])
    func serverWithoutAnIDIsRefused(json: String) async {
        let (service, transport) = service { _ in .json(json) }
        await #expect(throws: JellyfinAPIError.decodingError(kind: "empty server ID")) {
            try await service.discoverServer(rawInput: "nas")
        }
        #expect(transport.requests.count == 1, "an answer never falls back to http")
    }

    // MARK: - Signing In

    @Test(arguments: [
        (#","SessionInfo":{"Id":"s1","UserId":"u1"}"#, "s1"), (#","SessionInfo":{"Id":""}"#, nil),
        (#","SessionInfo":null"#, nil), (#","SessionInfo":7"#, nil), ("", nil),
    ])
    func sessionIDIsOptional(extra: String, expected: String?) async throws {
        let (service, _) = service { _ in .json(#"{"User":{"Id":"u1","Name":"n"},"AccessToken":"t"\#(extra)}"#) }
        let session = try await service.authenticate(serverURL: server, serverInfo: nil, username: "n", password: "p")
        #expect(session.sessionId == expected)
    }

    @Test func missingUserNameFallsBack() async throws {
        let (service, _) = service {
            $0.url?.path == "/QuickConnect/Connect"
                ? .json(#"{"Authenticated":true}"#) : .json(#"{"User":{"Id":"u1","Name":null},"AccessToken":"t"}"#)
        }
        let session = try await service.authenticate(serverURL: server, serverInfo: nil, username: "typed", password: "p")
        #expect(session.account.username == "typed")
        let pending = QuickConnectSession(secret: "s", code: "1", serverURL: server)
        guard case let .authenticated(approved) = try await service.pollQuickConnect(pending, serverInfo: nil) else {
            Issue.record("Not authenticated")
            return
        }
        #expect(approved.account.username == "u1")
    }

    // MARK: - Quick Connect

    @Test func quickConnectDateIsRead() async throws {
        for (date, expected) in [
            (#""2023-11-30T12:34:56.0000000Z""#, Date(timeIntervalSince1970: 1_701_347_696)), ("null", nil), (#""?""#, nil),
        ] {
            let (service, _) = service { _ in .json(#"{"Secret":"s","Code":"1","DateAdded":\#(date)}"#) }
            #expect(try await service.initiateQuickConnect(serverURL: server).dateAdded == expected)
        }
    }

    @Test(arguments: [#"{"Secret":"","Code":"1"}"#, #"{"Secret":"s","Code":""}"#, "{}"])
    func unusableQuickConnectAnswer(json: String) async {
        let (service, _) = service { _ in .json(json) }
        await #expect(throws: JellyfinAPIError.decodingError(kind: "empty Quick Connect code")) {
            try await service.initiateQuickConnect(serverURL: server)
        }
    }

    @Test(arguments: [(#","Secret":"rotated""#, "rotated"), (#","Secret":"""#, "s"), ("", "s")])
    func latestSecretSignsIn(extra: String, expected: String) async throws {
        let (service, transport) = service {
            $0.url?.path == "/QuickConnect/Connect"
                ? .json(#"{"Authenticated":true\#(extra)}"#) : .json(#"{"User":{"Id":"u","Name":"n"},"AccessToken":"t"}"#)
        }
        let pending = QuickConnectSession(secret: "s", code: "1", serverURL: server)
        _ = try await service.pollQuickConnect(pending, serverInfo: nil)
        #expect(transport.requests.last.flatMap(bodyText) == #"{"Secret":"\#(expected)"}"#)
    }

    // MARK: - Stored Sessions

    @Test func storedSessionIsCheckedAgainstTheTokensOwner() async throws {
        let (service, transport) = service { _ in .json(#"{"Id":"A"}"#) }
        try service.store.save(account("a"), accessToken: "ta")
        #expect(await service.validateStoredSession(of: account("a")) == .valid)
        #expect(transport.requests.map { $0.url?.absoluteString } == ["https://a.example/Users/Me"])
    }

    @Test func profileRefreshIgnoresCaseAndKeepsAKnownName() async throws {
        let (service, _) = service { _ in .json(#"{"Id":"A","PrimaryImageTag":"t2"}"#) }
        try await service.install(AuthenticatedSession(account: account("a"), accessToken: "ta"))
        try await service.restore()
        await service.profileRefresh?.value
        let stored = try #require(service.store.account(forKey: account("a").accountKey))
        #expect(stored.username == "Name" && stored.primaryImageTag == "t2" && stored.userId == "a")
        #expect(try service.store.accessToken(for: stored) == "ta")
    }

    // MARK: - Refused Tokens

    @Test func refusedTokenWithEscapedCharactersIsReported() async {
        let client = JellyfinClient(
            metadata: TestMetadata(), serverURL: server, userId: "u", accessToken: "a/b+c",
            transport: StubJellyfinTransport { _ in .status(401) },
        )
        await confirmation { confirm in
            client.setOnUnauthorized { _ in confirm() }
            _ = try? await client.send(JellyfinAuthRequests.Logout())
            // Anonymous, so its 401 says nothing about the token.
            _ = try? await client.send(JellyfinAuthRequests.PublicInfo())
        }
    }
}
