import Foundation
@testable import JellyfinSDK
import JellyfinSDKTesting
import Testing

/// Musicfin and Shiori: one login under fixed keys.
struct JellyfinSingleAccountMigrationTests {
    enum App: CaseIterable {
        case musicfin, shiori

        var configuration: JellyfinCredentialStoreConfiguration {
            self == .musicfin ? .musicfin : .shiori
        }

        var tokenKey: String {
            self == .musicfin ? "auth.accessToken" : "shiori.jellyfin.accessToken"
        }

        var account: JellyfinAccount {
            let serverURL = url("http://NAS.local:8096/jf")
            return self == .musicfin
                ? JellyfinAccount(serverURL: serverURL, userId: "u1", username: "alice")
                : JellyfinAccount(
                    serverURL: serverURL, serverId: "sid", serverName: "Home", userId: "u1", username: "alice",
                )
        }

        /// Writes what the released app writes.
        func seed(_ defaults: UserDefaults) {
            switch self {
                case .musicfin:
                    defaults.set("http://NAS.local:8096/jf", forKey: "server.url")
                    defaults.set("u1", forKey: "auth.userId")
                    defaults.set("alice", forKey: "auth.userName")
                    defaults.set("device", forKey: "device.id")
                case .shiori:
                    let session = #"{"serverURL":"http://NAS.local:8096/jf","serverName":"Home","serverId":"sid","#
                        + #""userId":"u1","username":"alice","deviceId":"device"}"#
                    defaults.set(Data(session.utf8), forKey: "shiori.jellyfin.session")
                    defaults.set("device", forKey: "shiori.jellyfin.deviceId")
            }
        }

        func hasLegacyMetadata(_ defaults: UserDefaults) -> Bool {
            ["auth.userId", "auth.userName", "shiori.jellyfin.session"].contains { defaults.object(forKey: $0) != nil }
        }
    }

    private let test = TestDefaults()
    private let secrets = InMemorySecretStore()
    private let movedTokenKey = "jellyfin.sdk.movedLegacyToken"

    private func store(_ app: App) -> JellyfinCredentialStore {
        JellyfinCredentialStore(configuration: app.configuration, secrets: secrets, defaults: test.defaults)
    }

    private func seed(_ app: App) -> String {
        app.seed(test.defaults)
        secrets.values = [app.tokenKey: "old"]
        return "token:\(app.account.accountKey)"
    }

    @Test(arguments: App.allCases)
    func loginIsKept(app: App) throws {
        let key = seed(app)
        for _ in 0 ..< 2 {
            #expect(store(app).currentAccount() == app.account)
            #expect(store(app).accounts() == [app.account])
            #expect(try store(app).accessToken(for: app.account) == "old")
            #expect(secrets.values == [key: "old"])
            #expect(!app.hasLegacyMetadata(test.defaults))
        }
        #expect(store(app).currentAccount()?.serverURL.absoluteString == "http://NAS.local:8096/jf")
        let deviceIdKey = app == .musicfin ? "device.id" : "shiori.jellyfin.deviceId"
        #expect(test.defaults.string(forKey: deviceIdKey) == "device")
        if app == .musicfin { #expect(test.defaults.string(forKey: "server.url") != nil) }
    }

    @Test(arguments: App.allCases)
    func signedOutAccountStaysGone(app: App) throws {
        _ = seed(app)
        #expect(try store(app).remove(app.account) == "old")
        #expect(store(app).accounts().isEmpty && store(app).currentAccount() == nil)
        #expect(secrets.values.isEmpty && !app.hasLegacyMetadata(test.defaults))
    }

    @Test(arguments: App.allCases)
    func failedCopyKeepsTheOldLoginInUse(app: App) throws {
        let key = seed(app)
        secrets.faults.writes = [key]
        #expect(store(app).currentAccount() == app.account)
        #expect(store(app).accounts() == [app.account])
        #expect(try store(app).accessToken(for: app.account) == "old")
        #expect(secrets.values == [app.tokenKey: "old"] && app.hasLegacyMetadata(test.defaults))

        secrets.faults = .init()
        #expect(store(app).currentAccount() == app.account)
        #expect(secrets.values == [key: "old"])
    }

    @Test(arguments: App.allCases)
    func signingOutBeforeTheCopySucceededErasesTheOldToken(app: App) throws {
        let key = seed(app)
        secrets.faults.writes = [key]
        secrets.faults.removals = [app.tokenKey]
        #expect(throws: JellyfinStorageError.credentialsNotErased) { try store(app).remove(app.account) }
        #expect(try store(app).accessToken(for: app.account) == "old")
        secrets.faults.removals = []
        #expect(try store(app).remove(app.account) == "old")
        #expect(!app.hasLegacyMetadata(test.defaults))
        #expect(store(app).accounts().isEmpty && secrets.values.isEmpty)
    }

    @Test(arguments: App.allCases)
    func lockedDeviceIsNotSignedOut(app: App) throws {
        _ = seed(app)
        secrets.faults.isLocked = true
        #expect(store(app).currentAccount() == app.account)
        #expect(throws: InMemorySecretStore.Fault.self) { try store(app).accessToken(for: app.account) }
        #expect(app.hasLegacyMetadata(test.defaults))
        secrets.faults = .init()
        #expect(try store(app).accessToken(for: app.account) == "old")
    }

    /// The old token could not be deleted; it must neither replace a later login nor survive the sign-out.
    @Test(arguments: App.allCases)
    func leftoverTokenIsNeverUsedAgain(app: App) throws {
        let key = seed(app)
        secrets.faults.removals = [app.tokenKey]
        #expect(store(app).currentAccount() == app.account)
        #expect(secrets.values == [key: "old", app.tokenKey: "old"])
        try store(app).save(app.account, accessToken: "fresh")
        #expect(try store(app).accessToken(for: app.account) == "fresh")
        #expect(throws: JellyfinStorageError.credentialsNotErased) { try store(app).remove(app.account) }

        secrets.faults.removals = []
        #expect(try store(app).accessToken(for: app.account) == "fresh")
        #expect(secrets.values == [key: "fresh"])
    }

    /// The deletion throws, or claims success while the token stays.
    @Test(arguments: App.allCases, [false, true])
    func failedErasureIsRepeated(app: App, silently: Bool) throws {
        let key = seed(app)
        if silently {
            secrets.faults.silentRemovals = [app.tokenKey]
        } else {
            secrets.faults.removals = [app.tokenKey]
        }
        for _ in 0 ..< 2 {
            #expect(store(app).currentAccount() == app.account)
            #expect(store(app).accounts() == [app.account])
            #expect(try store(app).accessToken(for: app.account) == "old")
            #expect(secrets.values == [key: "old", app.tokenKey: "old"])
            #expect(app.hasLegacyMetadata(test.defaults))
        }
        secrets.faults = .init()
        #expect(store(app).currentAccount() == app.account)
        #expect(secrets.values == [key: "old"])
        #expect(!app.hasLegacyMetadata(test.defaults))
        #expect(test.defaults.object(forKey: movedTokenKey) == nil)
    }

    /// Old metadata and token are both still there, next to newer data in every place a second migration would write to.
    @Test(arguments: App.allCases)
    func obsoleteTokenNeverReplacesNewerData(app: App) throws {
        let key = seed(app)
        secrets.faults.silentRemovals = [app.tokenKey]
        #expect(store(app).currentAccount() == app.account)
        let other = account("other")
        try store(app).save(other, accessToken: "to")
        let renamed = JellyfinAccount(
            serverURL: app.account.serverURL, serverId: "new", serverName: "New", userId: "u1", username: "renamed",
        )
        try store(app).save(renamed, accessToken: "fresh")
        store(app).setCurrent(other)
        #expect(app.hasLegacyMetadata(test.defaults))

        for _ in 0 ..< 2 {
            #expect(try store(app).accessToken(for: app.account) == "fresh")
            #expect(store(app).currentAccount() == other)
            #expect(store(app).accounts() == [renamed, other])
            #expect(app.hasLegacyMetadata(test.defaults))
        }
        store(app).clearCurrent()
        #expect(store(app).currentAccount() == nil)
        secrets.faults = .init()
        secrets.faults.reads = [app.tokenKey]
        #expect(store(app).currentAccount() == nil)

        secrets.faults = .init()
        #expect(try store(app).accessToken(for: app.account) == "fresh")
        #expect(secrets.values[key] == "fresh" && secrets.values[app.tokenKey] == nil)
        #expect(!app.hasLegacyMetadata(test.defaults))
    }

    /// An older version of the app signs in again while its previous token is still waiting to be deleted.
    @Test(arguments: App.allCases)
    func newerOldTokenIsMovedDespiteAFailedErasure(app: App) throws {
        let key = seed(app)
        secrets.faults.removals = [app.tokenKey]
        _ = store(app).accounts()
        secrets.values[app.tokenKey] = "newer"
        #expect(try store(app).accessToken(for: app.account) == "newer")
        secrets.faults = .init()
        #expect(try store(app).accessToken(for: app.account) == "newer")
        #expect(secrets.values == [key: "newer"])
    }

    /// Musicfin also writes "server.url" for its login screen, so the old metadata can come to describe another account.
    @Test func signingOutErasesAMovedTokenWhoseMetadataChanged() throws {
        let app = App.musicfin
        _ = seed(app)
        secrets.faults.silentRemovals = [app.tokenKey]
        #expect(store(app).currentAccount() == app.account)
        test.defaults.set("https://elsewhere.example", forKey: "server.url")
        #expect(store(app).accounts() == [app.account])
        #expect(throws: JellyfinStorageError.credentialsNotErased) { try store(app).remove(app.account) }
        secrets.faults = .init()
        #expect(try store(app).remove(app.account) == "old")
        #expect(secrets.values.isEmpty && store(app).accounts().isEmpty && !app.hasLegacyMetadata(test.defaults))
    }

    /// The Keychain is written at once, `UserDefaults` later: after a crash the old metadata can be back without its token.
    @Test(arguments: App.allCases)
    func migrationInterruptedAfterDeletingTheOldTokenIsCompleted(app: App) throws {
        let key = seed(app)
        secrets.values = [key: "old"]
        #expect(store(app).currentAccount() == app.account)
        #expect(try store(app).accessToken(for: app.account) == "old")
    }

    /// An older version of the app was used in between.
    @Test(arguments: App.allCases)
    func loginOfADowngradedAppIsTakenOver(app: App) throws {
        let other = account("other")
        try store(app).save(other, accessToken: "to")
        store(app).setCurrent(other)
        app.seed(test.defaults)
        try secrets.set("newer", forKey: app.tokenKey)
        #expect(store(app).currentAccount() == app.account)
        #expect(store(app).accounts() == [other, app.account])
        #expect(try store(app).accessToken(for: app.account) == "newer")
    }

    @Test(arguments: App.allCases)
    func nothingToMigrate(app: App) {
        #expect(store(app).currentAccount() == nil)
        app.seed(test.defaults)
        #expect(store(app).currentAccount() == nil, "metadata without a token is signed out")
        #expect(store(app).accounts().isEmpty)
    }

    /// The Keychain outlives the app's deletion.
    @Test(arguments: App.allCases)
    func tokenWithoutMetadataIsLeftAlone(app: App) {
        secrets.values = [app.tokenKey: "orphan"]
        #expect(store(app).accounts().isEmpty)
        #expect(secrets.values == [app.tokenKey: "orphan"])
    }

    @Test func missingServerIdentityIsFilledIn() async throws {
        _ = seed(.musicfin)
        let transport = StubJellyfinTransport { request in
            request.url?.lastPathComponent == "Public"
                ? .json(#"{"Id":"sid","ServerName":"Home"}"#) : .json(#"{"Id":"u1","Name":"alice"}"#)
        }
        let client = JellyfinClient(metadata: TestMetadata(), transport: transport)
        let service = JellyfinAuthService(client: client, store: store(.musicfin), transport: transport)
        #expect(try await service.restore() == App.musicfin.account)
        await service.profileRefresh?.value
        #expect(service.store.currentAccount()?.serverId == "sid")
        #expect(service.store.currentAccount()?.serverName == "Home")
        #expect(service.store.currentAccountKey == App.musicfin.account.accountKey)
    }
}

/// A new login of an account whose old token could not be moved before.
extension JellyfinSingleAccountMigrationTests {
    /// The deletion throws, or claims success while the token stays.
    @Test(arguments: App.allCases, [false, true])
    func newLoginSupersedesATokenThatWasNeverMoved(app: App, silently: Bool) throws {
        let key = seed(app)
        secrets.faults.writes = [key]
        #expect(try store(app).accessToken(for: app.account) == "old")
        #expect(test.defaults.object(forKey: movedTokenKey) == nil)

        // Saving migrates first; that copy fails again, and only the new token is written.
        secrets.faults = .init()
        secrets.faults.nextWrites = [key: 1]
        if silently {
            secrets.faults.silentRemovals = [app.tokenKey]
        } else {
            secrets.faults.removals = [app.tokenKey]
        }
        let store = store(app)
        try store.save(app.account, accessToken: "fresh")
        store.setCurrent(app.account)

        let record = [app.account.accountKey: JellyfinAccount.sha256Hex("old")]
        for reloaded in [store, self.store(app), self.store(app)] {
            #expect(app.hasLegacyMetadata(test.defaults))
            #expect(test.defaults.dictionary(forKey: movedTokenKey) as? [String: String] == record)
            #expect(try reloaded.accessToken(for: app.account) == "fresh")
            #expect(reloaded.currentAccount() == app.account)
            #expect(reloaded.accounts() == [app.account])
            #expect(secrets.values == [key: "fresh", app.tokenKey: "old"])
        }

        secrets.faults = .init()
        #expect(try self.store(app).accessToken(for: app.account) == "fresh")
        #expect(secrets.values == [key: "fresh"])
        #expect(!app.hasLegacyMetadata(test.defaults))
        #expect(test.defaults.object(forKey: movedTokenKey) == nil)
        #expect(self.store(app).currentAccount() == app.account)
    }

    /// Without reading the old token it cannot be recorded, but it must not come back either.
    @Test(arguments: App.allCases)
    func newLoginSupersedesAnUnreadableToken(app: App) throws {
        let key = seed(app)
        secrets.faults.reads = [app.tokenKey]
        secrets.faults.removals = [app.tokenKey]
        try store(app).save(app.account, accessToken: "fresh")
        #expect(secrets.values == [key: "fresh", app.tokenKey: "old"])

        secrets.faults.reads = []
        #expect(try store(app).accessToken(for: app.account) == "fresh")
        secrets.faults = .init()
        #expect(try store(app).accessToken(for: app.account) == "fresh")
        #expect(secrets.values == [key: "fresh"])
    }
}
