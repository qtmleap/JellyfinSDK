import Foundation
@testable import JellyfinSDK
import JellyfinSDKTesting
import Testing

struct JellyfinCredentialStoreTests {
    private let test = TestDefaults()
    private let secrets = InMemorySecretStore()
    private let first = account("a")
    private let second = account("b")

    private var store: JellyfinCredentialStore {
        JellyfinCredentialStore(secrets: secrets, defaults: test.defaults)
    }

    @Test func accountsSurviveARelaunch() throws {
        try store.save(first, accessToken: "ta")
        try store.save(second, accessToken: "tb")
        store.setCurrent(second)
        #expect(store.accounts() == [first, second])
        #expect(store.currentAccount() == second)
        #expect(try store.accessToken(for: first) == "ta")
        #expect(secrets.values == ["token:\(first.accountKey)": "ta", "token:\(second.accountKey)": "tb"])
    }

    @Test func savingAgainReplacesOnlyThatAccount() throws {
        try store.save(first, accessToken: "ta")
        try store.save(second, accessToken: "tb")
        let renamed = account("a", name: "Renamed")
        try store.save(renamed, accessToken: "ta2")
        #expect(store.accounts() == [renamed, second])
        #expect(try store.accessToken(for: first) == "ta2")
    }

    @Test func tokensAreNeverWrittenToDefaults() throws {
        try store.save(first, accessToken: "very-secret-token")
        let stored = test.defaults.persistentDomain(forName: test.suite) ?? [:]
        let text = stored.values.map { ($0 as? Data).map { String(bytes: $0, encoding: .utf8) ?? "" } ?? "\($0)" }
        #expect(!text.isEmpty && !text.joined().contains("very-secret-token"))
    }

    @Test func eraseReportsAValueThatStays() throws {
        struct Stubborn: JellyfinSecretStore {
            func string(forKey _: String) throws -> String? {
                "still here"
            }

            func set(_: String, forKey _: String) throws {}
            func remove(_: String) throws {}
        }
        #expect(throws: JellyfinStorageError.credentialsNotErased) { try Stubborn().erase("k") }
        secrets.values = ["k": "v"]
        secrets.faults.reads = ["k"]
        #expect(throws: JellyfinStorageError.credentialsNotErased, "the read-back failed") { try secrets.erase("k") }
        secrets.faults = .init()
        try secrets.erase("missing")
    }

    @Test func failedRemovalCanBeRepeated() throws {
        try store.save(first, accessToken: "ta")
        store.setCurrent(first)
        secrets.faults.removals = ["token:\(first.accountKey)"]
        #expect(throws: JellyfinStorageError.credentialsNotErased) { try store.remove(first) }
        #expect(store.currentAccount() == first)
        #expect(try store.accessToken(for: first) == "ta")
        secrets.faults = .init()
        #expect(try store.remove(first) == "ta")
        #expect(store.accounts().isEmpty && store.currentAccountKey == nil && secrets.values.isEmpty)
        #expect(try store.remove(first) == nil)
    }

    @Test func unreadableAccountsAreSetAsideOnce() throws {
        try store.save(first, accessToken: "ta")
        let key = "jellyfin.sdk.accounts"
        let good = try String(data: #require(test.defaults.data(forKey: key)), encoding: .utf8)?.dropFirst().dropLast() ?? ""
        test.defaults.set(Data("[{\"userId\":\"x\"},\(good),7]".utf8), forKey: key)
        for _ in 0 ..< 2 {
            #expect(store.accounts() == [first])
            let quarantined = test.defaults.array(forKey: "jellyfin.sdk.quarantinedAccounts") as? [Data]
            #expect(quarantined == [Data(#"{"userId":"x"}"#.utf8), Data("7".utf8)])
        }
        try store.save(account("x"), accessToken: "tx")
        #expect(throws: JellyfinStorageError.ambiguousUserId) { try store.account(uniqueUserId: "x") }
        #expect(try store.account(uniqueUserId: "a") == first)
    }

    @Test(arguments: [#"[{"userId": tru"#, #"{"not":"a list"}"#, ""])
    func unreadableListIsKeptByteForByte(blob: String) throws {
        test.defaults.set(Data(blob.utf8), forKey: "jellyfin.sdk.accounts")
        #expect(store.accounts().isEmpty)
        try store.save(first, accessToken: "ta")
        #expect(store.accounts() == [first])
        #expect(test.defaults.array(forKey: "jellyfin.sdk.quarantinedAccounts") as? [Data] == [Data(blob.utf8)])
    }

    @Test func concurrentSavesLoseNoAccount() async throws {
        let (secrets, suite) = (secrets, test.suite)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0 ..< 20 {
                group.addTask {
                    let defaults = try #require(UserDefaults(suiteName: suite))
                    let store = JellyfinCredentialStore(secrets: secrets, defaults: defaults)
                    try store.save(account("u\(index)"), accessToken: "t\(index)")
                }
            }
            try await group.waitForAll()
        }
        #expect(Set(store.accounts().map(\.userId)).count == 20)
    }

    @Test func storedAccountKeyIsNotTrusted() throws {
        let json = #"{"accountKey":"forged","serverURL":"https://a.example","userId":"a","username":"n"}"#
        let decoded = try JSONDecoder().decode(JellyfinAccount.self, from: Data(json.utf8))
        #expect(decoded.accountKey == first.accountKey)
    }
}
