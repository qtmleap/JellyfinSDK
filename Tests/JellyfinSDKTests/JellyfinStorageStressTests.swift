import Foundation
@testable import JellyfinSDK
import JellyfinSDKTesting
import Testing

/// How deleting a Keychain entry goes wrong.
enum StorageRemovalFault: CaseIterable {
    case none, throwing, silent

    func apply(to key: String, in faults: inout InMemorySecretStore.Faults) {
        switch self {
            case .none: break
            case .throwing: faults.removals.insert(key)
            case .silent: faults.silentRemovals.insert(key)
        }
    }
}

/// A released app, whose older version stored logins without this package.
enum StoragePreset: CaseIterable {
    case kotatsu, musicfin, shiori

    private var singleAccountApp: JellyfinSingleAccountMigrationTests.App {
        self == .musicfin ? .musicfin : .shiori
    }

    var configuration: JellyfinCredentialStoreConfiguration {
        self == .kotatsu ? .kotatsu : singleAccountApp.configuration
    }

    var account: JellyfinAccount {
        singleAccountApp.account
    }

    var legacyKey: String {
        self == .kotatsu ? "token:u1" : singleAccountApp.tokenKey
    }

    /// Writes what the older version writes when `account` signs in.
    func signInWithOldVersion(_ token: String, defaults: UserDefaults, secrets: InMemorySecretStore) {
        if self == .kotatsu {
            defaults.set(Data("[\(kotatsuJSON(account))]".utf8), forKey: KotatsuKeys.accounts)
            defaults.set(account.userId, forKey: KotatsuKeys.currentUserId)
        } else {
            singleAccountApp.seed(defaults)
        }
        secrets.values[legacyKey] = token
    }
}

private enum KotatsuKeys {
    static let accounts = "app.jellyfin.tvos.storedUsers"
    static let currentUserId = "app.jellyfin.tvos.currentUserId"
    static let digests = "app.jellyfin.tvos.quarantinedLegacyTokens"
    static let unresolved = "app.jellyfin.tvos.quarantinedLegacyTokens.unresolved"
    static let unreadableAccounts = "app.jellyfin.tvos.quarantinedStoredUsers"
}

private func kotatsuJSON(_ account: JellyfinAccount) -> String {
    #"{"profile":{"id":"\#(account.userId)","name":"\#(account.username)","serverId":"\#(account.serverId ?? "")","#
        + #""hasParentalControls":false},"server":{"id":"\#(account.serverId ?? "")","#
        + #""name":"\#(account.serverName ?? "")","url":"\#(account.serverURL)"}}"#
}

private func tokenKey(_ account: JellyfinAccount) -> String {
    "token:\(account.accountKey)"
}

// MARK: - Unreadable Old Tokens

/// The old token cannot be read while its only owner signs in again.
struct UnreadableLegacyTokenStressTests {
    private let test = TestDefaults()
    private let secrets = InMemorySecretStore()
    private let owner = account("shared")
    private let rival = account("shared", server: "https://b.example")
    private let legacyKey = "token:shared"

    /// A new instance each time, like after a relaunch.
    private var store: JellyfinCredentialStore {
        JellyfinCredentialStore(configuration: .kotatsu, secrets: secrets, defaults: test.defaults)
    }

    private var unresolved: [String]? {
        test.defaults.stringArray(forKey: KotatsuKeys.unresolved)
    }

    private func seed(_ accounts: [JellyfinAccount]) {
        test.defaults.set(Data("[\(accounts.map(kotatsuJSON).joined(separator: ","))]".utf8), forKey: KotatsuKeys.accounts)
    }

    /// - Parameter isStored: `false` when only the Keychain entry is left, which outlives the app's deletion.
    @Test(arguments: [true, false], StorageRemovalFault.allCases)
    func neverReplacesTheNewLogin(isStored: Bool, removal: StorageRemovalFault) throws {
        if isStored { seed([owner]) }
        secrets.values = [legacyKey: "obsolete"]
        secrets.faults.reads = [legacyKey]
        try store.save(owner, accessToken: "fresh")
        store.setCurrent(owner)
        for _ in 0 ..< 2 {
            #expect(unresolved == ["shared"])
            #expect(try store.accessToken(for: owner) == "fresh")
            #expect(secrets.values == [tokenKey(owner): "fresh", legacyKey: "obsolete"])
        }

        // Readable again, but perhaps not deletable yet: from here on the digest has to protect the new login.
        secrets.faults = .init()
        removal.apply(to: legacyKey, in: &secrets.faults)
        for _ in 0 ..< 2 {
            #expect(try store.accessToken(for: owner) == "fresh")
            #expect(store.currentAccount() == owner)
            #expect(unresolved == nil)
            #expect(secrets.values[legacyKey] == (removal == .none ? nil : "obsolete"))
        }

        secrets.faults = .init()
        #expect(try store.accessToken(for: owner) == "fresh")
        #expect(secrets.values == [tokenKey(owner): "fresh"])
        #expect(test.defaults.object(forKey: KotatsuKeys.digests) == nil && unresolved == nil)

        // Nothing is left that could condemn a later login of an older version.
        secrets.values[legacyKey] = "newer"
        #expect(try store.accessToken(for: owner) == "newer")
        #expect(secrets.values == [tokenKey(owner): "newer"])
    }

    /// The obsolete token has no owner any more, so it neither blocks a second account nor goes to it.
    @Test func isNotGivenToALaterAccount() throws {
        seed([owner])
        secrets.values = [legacyKey: "obsolete"]
        secrets.faults.reads = [legacyKey]
        #expect(throws: JellyfinStorageError.credentialsNotSaved) { try store.save(rival, accessToken: "rival") }
        try store.save(owner, accessToken: "fresh")
        try store.save(rival, accessToken: "rival")
        #expect(throws: JellyfinStorageError.ambiguousUserId) { try store.account(uniqueUserId: "shared") }
        #expect(try store.remove(owner) == "fresh")
        #expect(try store.accessToken(for: rival) == "rival")
        secrets.faults = .init()
        #expect(try store.accessToken(for: rival) == "rival")
        #expect(secrets.values == [tokenKey(rival): "rival"])
    }

    /// Signing out must not claim success while the old token may still be there.
    @Test func signingOutWaitsUntilItIsErased() throws {
        seed([owner])
        secrets.values = [legacyKey: "obsolete"]
        secrets.faults.reads = [legacyKey]
        try store.save(owner, accessToken: "fresh")
        #expect(throws: JellyfinStorageError.credentialsNotErased) { try store.remove(owner) }
        #expect(store.accounts() == [owner])
        secrets.faults = .init()
        #expect(try store.remove(owner) == "fresh")
        #expect(secrets.values.isEmpty && store.accounts().isEmpty && unresolved == nil)
    }

    // MARK: - Unreadable Accounts

    /// The accounts before and after broken ones stay, and a broken one keeps the old token from being claimed.
    @Test(arguments: [false, true])
    func partlyCorruptListIsSalvagedAcrossRelaunches(isTokenUnreadable: Bool) throws {
        let other = account("other")
        let corrupt = [#"{"profile":{"id":"shared"}}"#, "7", "null", #"{"profile":[],"server":3}"#]
        let elements = [kotatsuJSON(owner), corrupt[0], corrupt[1], kotatsuJSON(other), corrupt[2], corrupt[3]]
        test.defaults.set(Data("[\(elements.joined(separator: ","))]".utf8), forKey: KotatsuKeys.accounts)
        secrets.values = [legacyKey: "ambiguous", "token:other": "to"]
        if isTokenUnreadable { secrets.faults.reads = [legacyKey] }
        for _ in 0 ..< 3 {
            #expect(store.accounts() == [owner, other])
            #expect(try store.accessToken(for: owner) == nil)
            #expect(try store.accessToken(for: other) == "to")
            #expect(test.defaults.array(forKey: KotatsuKeys.unreadableAccounts) as? [Data] == corrupt.map { Data($0.utf8) })
            #expect(unresolved == (isTokenUnreadable ? ["shared"] : nil))
        }
        secrets.faults = .init()
        #expect(try store.accessToken(for: owner) == nil)
        #expect(unresolved == nil && secrets.values[legacyKey] == "ambiguous")

        try store.save(owner, accessToken: "fresh")
        #expect(try store.accessToken(for: owner) == "fresh")
        #expect(secrets.values == [tokenKey(owner): "fresh", tokenKey(other): "to"])
    }

    /// The whole list is lost, so the user signs in again while the old token cannot be read.
    @Test(arguments: ["[{\"profile\":", "", "{}", "no JSON"])
    func corruptListDoesNotReviveTheOldToken(blob: String) throws {
        test.defaults.set(Data(blob.utf8), forKey: KotatsuKeys.accounts)
        secrets.values = [legacyKey: "obsolete"]
        secrets.faults.reads = [legacyKey]
        #expect(store.accounts().isEmpty)
        try store.save(owner, accessToken: "fresh")
        #expect(try store.accessToken(for: owner) == "fresh")
        secrets.faults = .init()
        for _ in 0 ..< 2 {
            #expect(store.accounts() == [owner])
            #expect(try store.accessToken(for: owner) == "fresh")
            #expect(secrets.values == [tokenKey(owner): "fresh"])
            #expect(test.defaults.array(forKey: KotatsuKeys.unreadableAccounts) as? [Data] == [Data(blob.utf8)])
        }
    }
}

// MARK: - Presets

struct PresetStorageStressTests {
    private let test = TestDefaults()
    private let secrets = InMemorySecretStore()

    private func store(_ preset: StoragePreset) -> JellyfinCredentialStore {
        JellyfinCredentialStore(configuration: preset.configuration, secrets: secrets, defaults: test.defaults)
    }

    @Test(arguments: StoragePreset.allCases)
    func sameUserOnSeveralServersStaysApart(preset: StoragePreset) throws {
        let servers = ["https://a.example", "https://b.example", "https://a.example/jf", "http://a.example:8096"]
        let accounts = servers.map { account("AbC", server: $0, name: "alice") }
        for (index, account) in accounts.enumerated() {
            try store(preset).save(account, accessToken: "t\(index)")
        }
        #expect(Set(accounts.map(\.accountKey)).count == servers.count)
        #expect(throws: JellyfinStorageError.ambiguousUserId) { try store(preset).account(uniqueUserId: "AbC") }

        // The server may write the user ID in another case; the stored one names the token and stays.
        store(preset).updateProfile(of: accounts[1], with: JellyfinUser(id: "aBc", name: "bob", primaryImageTag: "img"))
        #expect(store(preset).accounts().map(\.username) == ["alice", "bob", "alice", "alice"])
        #expect(store(preset).accounts().map(\.accountKey) == accounts.map(\.accountKey))
        #expect(store(preset).account(forKey: accounts[1].accountKey)?.userId == "AbC")
        #expect(store(preset).account(forKey: accounts[1].accountKey)?.primaryImageTag == "img")
        store(preset).updateProfile(of: accounts[0], with: JellyfinUser(id: "abcd", name: "stranger"))
        #expect(store(preset).account(forKey: accounts[0].accountKey) == accounts[0])

        store(preset).setCurrent(accounts[2])
        #expect(try store(preset).remove(accounts[0]) == "t0")
        #expect(store(preset).currentAccountKey == accounts[2].accountKey)
        for index in 1 ..< accounts.count {
            #expect(try store(preset).accessToken(for: accounts[index]) == "t\(index)")
        }
        #expect(secrets.values.count == accounts.count - 1)
    }

    /// Downgrading, signing in there and upgrading again, several times. The latest login always wins.
    @Test(arguments: StoragePreset.allCases, StorageRemovalFault.allCases)
    func latestLoginSurvivesDowngrades(preset: StoragePreset, removal: StorageRemovalFault) throws {
        let account = preset.account
        for cycle in 0 ..< 3 {
            preset.signInWithOldVersion("old\(cycle)", defaults: test.defaults, secrets: secrets)
            removal.apply(to: preset.legacyKey, in: &secrets.faults)
            for _ in 0 ..< 2 {
                #expect(try store(preset).accessToken(for: account) == "old\(cycle)")
                #expect(store(preset).currentAccount() == account)
                #expect(store(preset).accounts() == [account])
            }
            try store(preset).save(account, accessToken: "new\(cycle)")
            for _ in 0 ..< 2 {
                #expect(try store(preset).accessToken(for: account) == "new\(cycle)")
                #expect(secrets.values[preset.legacyKey] == (removal == .none ? nil : "old\(cycle)"))
            }
            secrets.faults = .init()
            #expect(try store(preset).accessToken(for: account) == "new\(cycle)")
            #expect(secrets.values == [tokenKey(account): "new\(cycle)"])
        }
    }

    /// Whichever of the two entries resists, the account stays usable until both are gone.
    @Test(arguments: StoragePreset.allCases, StorageRemovalFault.allCases)
    func signingOutIsAllOrNothing(preset: StoragePreset, legacyFault: StorageRemovalFault) throws {
        for fault in StorageRemovalFault.allCases {
            preset.signInWithOldVersion("token", defaults: test.defaults, secrets: secrets)
            legacyFault.apply(to: preset.legacyKey, in: &secrets.faults)
            fault.apply(to: tokenKey(preset.account), in: &secrets.faults)
            #expect(store(preset).currentAccount() == preset.account)
            if legacyFault != .none || fault != .none {
                for _ in 0 ..< 2 {
                    #expect(throws: JellyfinStorageError.credentialsNotErased) { try store(preset).remove(preset.account) }
                    #expect(store(preset).currentAccount() == preset.account)
                    #expect(try store(preset).accessToken(for: preset.account) == "token")
                }
                secrets.faults = .init()
            }
            #expect(try store(preset).remove(preset.account) == "token")
            #expect(secrets.values.isEmpty)
            #expect(store(preset).accounts().isEmpty && store(preset).currentAccount() == nil)
        }
    }

    /// Success is only reported when the value is certainly gone. A failure does not say whether it is.
    @Test(arguments: ["v", nil])
    func eraseIsVerified(value: String?) {
        typealias Outcome = (isErased: Bool, remaining: String?)
        let cases: [(expected: Outcome, change: (inout InMemorySecretStore.Faults) -> Void)] = [
            ((true, nil), { _ in }), ((value == nil, value), { $0.silentRemovals = ["k"] }),
            ((false, value), { $0.removals = ["k"] }), ((false, nil), { $0.reads = ["k"] }),
            ((false, value), { $0.isLocked = true }), ((false, value), { $0.silentRemovals = ["k"]; $0.reads = ["k"] }),
        ]
        for (index, (expected, change)) in cases.enumerated() {
            (secrets.values, secrets.faults) = (["k": value, "other": "o"].compactMapValues(\.self), .init())
            change(&secrets.faults)
            let thrown: (any Error)? = { do { try secrets.erase("k"); return nil } catch { return error } }()
            #expect((thrown == nil) == expected.isErased, "\(index)")
            #expect(thrown as? JellyfinStorageError == (expected.isErased ? nil : .credentialsNotErased), "\(index)")
            #expect(secrets.values == ["k": expected.remaining, "other": "o"].compactMapValues(\.self), "\(index)")
        }
    }
}

// MARK: - Concurrency

/// Many tasks, each with its own store and service, on the same defaults and Keychain.
struct ConcurrentStorageStressTests {
    private let test = TestDefaults()
    private let secrets = InMemorySecretStore()

    /// Answers with the user of the host, whose ID the server writes in uppercase.
    private static let transport = StubJellyfinTransport { request in
        guard request.url?.lastPathComponent == "Me", let host = request.url?.host() else { return .status(204) }
        return .json(#"{"Id":"\#(host.prefix { $0 != "." }.uppercased())","Name":"refreshed"}"#)
    }

    private static func service(_ store: JellyfinCredentialStore) -> JellyfinAuthService {
        JellyfinAuthService(
            client: JellyfinClient(metadata: TestMetadata(), transport: transport), store: store, transport: transport,
        )
    }

    /// Every account belongs to one kind of task, so the end result does not depend on the order.
    @Test(arguments: StoragePreset.allCases)
    func parallelChangesLoseNothing(preset: StoragePreset) async throws {
        let survivors = (0 ..< 4).map { account("u\($0)", server: "https://u\($0).example") }
        let newcomers = (0 ..< 6).map { account("new\($0)") }
        let (secrets, suite) = (secrets, test.suite)
        @Sendable func makeStore() throws -> JellyfinCredentialStore {
            let defaults = try #require(UserDefaults(suiteName: suite))
            return JellyfinCredentialStore(configuration: preset.configuration, secrets: secrets, defaults: defaults)
        }
        for (index, survivor) in survivors.enumerated() {
            try makeStore().save(survivor, accessToken: "token-u\(index)")
            guard preset == .kotatsu else { continue }
            // Left by an older version, so that the tasks also compete to move it.
            secrets.values[tokenKey(survivor)] = "outdated"
            secrets.values["token:u\(index)"] = "token-u\(index)"
        }
        try makeStore().setCurrent(survivors[0])

        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0 ..< 6 {
                let survivor = survivors[index % survivors.count]
                group.addTask {
                    let service = try Self.service(makeStore())
                    for _ in 0 ..< 5 {
                        try await service.switchAccount(to: survivor.accountKey)
                        await service.profileRefresh?.value
                    }
                }
                group.addTask {
                    let (store, transient) = try (makeStore(), account("gone\(index)"))
                    for round in 0 ..< 5 {
                        try store.save(transient, accessToken: "gone\(round)")
                        #expect(try store.accessToken(for: transient) == "gone\(round)")
                        try await Self.service(store).signOut(transient)
                        #expect(try store.accessToken(for: transient) == nil)
                        store.updateProfile(of: transient, with: JellyfinUser(id: transient.userId, name: "revived"))
                    }
                }
                group.addTask {
                    let (store, newcomer) = try (makeStore(), newcomers[index])
                    for round in 0 ..< 5 {
                        try store.save(newcomer, accessToken: "token-new\(index)-\(round)")
                        store.updateProfile(of: newcomer, with: JellyfinUser(id: "NEW\(index)", name: "renamed"))
                    }
                }
                group.addTask {
                    let store = try makeStore()
                    for _ in 0 ..< 5 {
                        #expect(try store.accessToken(for: survivor) == "token-\(survivor.userId)")
                        #expect(Set(survivors.map(\.id)).isSubset(of: store.accounts().map(\.id)))
                        #expect(survivors.map(\.id).contains(store.currentAccountKey ?? "none"))
                    }
                }
            }
            try await group.waitForAll()
        }

        let store = try makeStore()
        let stored = store.accounts()
        #expect(stored.map(\.id).sorted() == (survivors + newcomers).map(\.id).sorted())
        #expect(stored.allSatisfy { $0.username == ($0.userId.hasPrefix("new") ? "renamed" : "refreshed") })
        let tokens = survivors.map { (tokenKey($0), "token-\($0.userId)") }
            + newcomers.map { (tokenKey($0), "token-\($0.userId)-4") }
        #expect(secrets.values == Dictionary(uniqueKeysWithValues: tokens), "no token is lost, mixed up or left over")
        let current = try #require(store.currentAccount())
        #expect(survivors.map(\.id).contains(current.id))
        if preset == .kotatsu {
            #expect(test.defaults.string(forKey: KotatsuKeys.currentUserId) == current.userId)
        }
    }
}
