import Foundation
@testable import JellyfinSDK
import JellyfinSDKTesting
import Testing

/// Several clients that share one store, such as an app with a window per account.
struct JellyfinSignOutIsolationTests {
    private let test = TestDefaults()
    private let secrets = InMemorySecretStore()

    private func service(client: JellyfinClient? = nil) -> JellyfinAuthService {
        JellyfinAuthService(
            client: client ?? JellyfinClient(metadata: TestMetadata(), transport: StubJellyfinTransport { _ in .status(500) }),
            store: JellyfinCredentialStore(secrets: secrets, defaults: test.defaults),
            transport: StubJellyfinTransport { _ in .status(204) },
        )
    }

    private func login(_ userId: String, server: String = "https://a.example") -> AuthenticatedSession {
        AuthenticatedSession(account: account(userId, server: server), accessToken: "t-\(userId)")
    }

    /// The store's current account is the one selected last, by whichever client.
    @Test func signingOutTheStoresCurrentAccountSparesAClientThatUsesAnother() async throws {
        let (first, second) = (service(), service())
        try await first.install(login("a"))
        try await second.install(login("b"))
        #expect(first.store.currentAccount() == account("b"))
        let before = first.client.session

        try await first.signOut(account("b"))

        #expect(first.client.session == before)
        #expect(first.store.accounts() == [account("a")])
    }

    @Test func signingOutReachesTheOwnClientEvenIfAnotherAccountIsCurrent() async throws {
        let (first, second) = (service(), service())
        try await first.install(login("a"))
        try await second.install(login("b"))

        try await first.signOut(account("a"))

        #expect(first.client.accessToken == nil && first.client.userId == nil)
        #expect(second.client.accessToken == "t-b")
        #expect(second.store.currentAccount() == account("b"))
    }

    @Test func theSameUserIDOnAnotherServerIsAnotherAccount() async throws {
        let service = service()
        try await service.install(login("u", server: "https://b.example"))
        try await service.install(login("u"))
        try await service.signOut(account("u", server: "https://b.example"))
        #expect(service.client.accessToken == "t-u" && service.client.serverURL == url("https://a.example"))
    }

    @Test func aClientCreatedWithoutAUserIDIsRecognizedByItsToken() async throws {
        let client = JellyfinClient(
            metadata: TestMetadata(), serverURL: url("https://a.example"), accessToken: "t-a",
            transport: StubJellyfinTransport { _ in .status(500) },
        )
        let service = service(client: client)
        for session in [login("a"), login("b")] {
            try service.store.save(session.account, accessToken: session.accessToken)
        }
        try await service.signOut(account("b"))
        #expect(client.accessToken == "t-a")
        try await service.signOut(account("a"))
        #expect(client.accessToken == nil)
    }

    /// Independent servers may hand out identical tokens.
    @Test func withoutAUserIDTheSameTokenOnAnotherServerIsAnotherLogin() async throws {
        let client = JellyfinClient(
            metadata: TestMetadata(), serverURL: url("https://b.example"), accessToken: "shared",
            transport: StubJellyfinTransport { _ in .status(500) },
        )
        let service = service(client: client)
        let elsewhere = account("u", server: "https://a.example")
        try service.store.save(elsewhere, accessToken: "shared")
        let before = client.session

        try await service.signOut(elsewhere)

        #expect(client.session == before)
        #expect(service.store.accounts().isEmpty)
    }

    @Test func withoutAUserIDAnotherSpellingOfTheSameServerStillMatches() async throws {
        let client = JellyfinClient(
            metadata: TestMetadata(), serverURL: url("HTTPS://A.example:443/"), accessToken: "shared",
            transport: StubJellyfinTransport { _ in .status(500) },
        )
        let service = service(client: client)
        try service.store.save(account("u"), accessToken: "shared")

        try await service.signOut(account("u"))

        #expect(client.accessToken == nil)
    }

    /// The login may change on another thread between reading it and ending it.
    @Test func anOutdatedSnapshotEndsNothing() {
        let client = JellyfinClient(metadata: TestMetadata(), transport: StubJellyfinTransport { _ in .status(500) })
        client.activate(login("a"))
        let outdated = client.session
        client.activate(login("b"))
        let current = client.session

        #expect(!client.deactivate(outdated))
        #expect(client.session == current)
        #expect(client.deactivate(current))
        #expect(client.accessToken == nil && client.serverURL == url("https://a.example"))
    }
}

struct JellyfinPrivacyManifestTests {
    @Test func theManifestIsBundledAndDeclaresUserDefaults() throws {
        let file = try #require(Bundle.module.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let root = try #require(
            try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any],
        )
        #expect(root["NSPrivacyTracking"] as? Bool == false)
        let types = try #require(root["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        #expect(types.count == 1)
        #expect(types.first?["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults")
        #expect(types.first?["NSPrivacyAccessedAPITypeReasons"] as? [String] == ["CA92.1"])
    }
}
