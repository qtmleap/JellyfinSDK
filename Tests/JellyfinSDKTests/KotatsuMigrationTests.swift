import Foundation
@testable import JellyfinSDK
import JellyfinSDKTesting
import Testing

/// Ported from KotatsuCore's storage tests: the released app's data must keep its meaning.
struct KotatsuMigrationTests {
    private let test = TestDefaults()
    private let secrets = InMemorySecretStore()
    /// The same user ID on two servers, and another user.
    private let first = JellyfinAccount(serverURL: url("http://h:1/a"), serverId: "a", serverName: "A", userId: "shared", username: "U")
    private let second = JellyfinAccount(serverURL: url("http://h:1/b"), serverId: "b", serverName: "B", userId: "shared", username: "U")
    private let other = JellyfinAccount(serverURL: url("http://h:1/a"), serverId: "a", serverName: "A", userId: "other", username: "U")
    private let legacyKey = "token:shared"

    private var store: JellyfinCredentialStore {
        JellyfinCredentialStore(configuration: .kotatsu, secrets: secrets, defaults: test.defaults)
    }

    private func key(_ account: JellyfinAccount) -> String {
        "token:\(account.accountKey)"
    }

    /// What `JSONEncoder` makes of Kotatsu's `StoredUser`.
    private func json(_ account: JellyfinAccount) -> String {
        let image = "\(account.serverURL)/Users/\(account.userId)/Images/Primary?tag=img&quality=90"
        return #"{"profile":{"id":"\#(account.userId)","name":"U","serverId":"\#(account.serverId ?? "")","#
            + #""hasParentalControls":true,"primaryImageURL":"\#(image)"},"#
            + #""server":{"id":"\#(account.serverId ?? "")","name":"\#(account.serverName ?? "")","#
            + #""url":"\#(account.serverURL)","version":"10.9"}}"#
    }

    private func seed(_ elements: [String]) {
        test.defaults.set(Data("[\(elements.joined(separator: ","))]".utf8), forKey: "app.jellyfin.tvos.storedUsers")
    }

    private func keys(_ accounts: [JellyfinAccount]) -> [String] {
        accounts.map(\.accountKey)
    }

    private func storedJSON() throws -> [[String: [String: AnyHashable]]] {
        let data = try #require(test.defaults.data(forKey: "app.jellyfin.tvos.storedUsers"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [[String: [String: AnyHashable]]])
    }

    // MARK: - Format

    @Test func scopedLoginIsReadInPlace() throws {
        seed([json(first), json(other)])
        let before = test.defaults.data(forKey: "app.jellyfin.tvos.storedUsers")
        secrets.values = [key(first): "ta", key(other): "to"]
        test.defaults.set(other.accountKey, forKey: "app.jellyfin.tvos.currentAccountKey")
        #expect(keys(store.accounts()) == keys([first, other]))
        #expect(store.currentAccountKey == other.accountKey)
        #expect(store.currentAccount()?.primaryImageTag == "img")
        #expect(try store.accessToken(for: first) == "ta")
        #expect(test.defaults.data(forKey: "app.jellyfin.tvos.storedUsers") == before)
        #expect(secrets.values == [key(first): "ta", key(other): "to"])
    }

    @Test func updatesKeepWhatOnlyKotatsuKnows() throws {
        seed([json(first)])
        store.updateProfile(of: first, with: JellyfinUser(id: "shared", name: "New", primaryImageTag: "img2"))
        let row = try #require(try storedJSON().first)
        #expect(row["profile"] == [
            "id": "shared", "name": "New", "serverId": "a", "hasParentalControls": true,
            "primaryImageURL": "http://h:1/a/UserImage?quality=90&tag=img2&userId=shared",
        ])
        #expect(row["server"] == ["id": "a", "name": "A", "url": "http://h:1/a", "version": "10.9"])
        store.updateProfile(of: first, with: JellyfinUser(id: "stranger", name: "Wrong"))
        #expect(store.accounts().map(\.username) == ["New"])
    }

    /// Everything the released app's decoder requires is there.
    @Test func newAccountsStayReadableForOlderVersions() throws {
        try store.save(first, accessToken: "ta")
        store.setCurrent(first)
        let row = try #require(try storedJSON().first)
        #expect(row["profile"] == ["id": "shared", "name": "U", "serverId": "a", "hasParentalControls": false])
        #expect(row["server"] == ["id": "a", "name": "A", "url": "http://h:1/a"])
        #expect(test.defaults.string(forKey: "app.jellyfin.tvos.currentUserId") == "shared")
        #expect(store.accounts() == [first])
    }

    // MARK: - Old Tokens

    @Test func ownedTokenIsMovedAndPointerResolved() {
        seed([json(first), json(other)])
        secrets.values = [legacyKey: "old", "token:other": "old-other"]
        test.defaults.set("shared", forKey: "app.jellyfin.tvos.currentUserId")
        #expect(store.currentAccountKey == first.accountKey)
        #expect(secrets.values == [key(first): "old", key(other): "old-other"])
    }

    @Test func tokenOfADowngradedAppIsNewer() throws {
        seed([json(first)])
        secrets.values = [key(first): "older", legacyKey: "newer"]
        #expect(try store.accessToken(for: first) == "newer")
        #expect(secrets.values == [key(first): "newer"])
    }

    @Test func ambiguousTokenBelongsToNobody() throws {
        seed([json(first), json(second)])
        secrets.values = [legacyKey: "ambiguous"]
        #expect(try store.accessToken(for: first) == nil)
        #expect(try store.accessToken(for: second) == nil)
        #expect(secrets.values == [legacyKey: "ambiguous"])

        secrets.values[legacyKey] = "changed"
        _ = store.accounts()
        #expect(try store.remove(second) == nil)
        #expect(try store.accessToken(for: first) == nil)
        #expect(secrets.values.isEmpty)
        #expect(test.defaults.object(forKey: "app.jellyfin.tvos.quarantinedLegacyTokens") == nil)

        secrets.values[legacyKey] = "fresh login of an older version"
        #expect(try store.accessToken(for: first) == "fresh login of an older version")
    }

    /// Forgetting the digest while the token cannot be read would later hand the token to the wrong account.
    @Test func quarantineOutlivesAnUnreadableKeychain() throws {
        seed([json(first), json(second)])
        secrets.values = [legacyKey: "ambiguous"]
        _ = store.accounts()
        seed([json(first)])
        secrets.faults.isLocked = true
        _ = store.accounts()
        secrets.faults = .init()
        #expect(try store.accessToken(for: first) == nil)
        #expect(secrets.values.isEmpty)
    }

    /// The token could not be read while it was ambiguous, so there is no digest that tells it from a later one.
    @Test func tokenThatWasUnreadableWhileAmbiguousBelongsToNobody() throws {
        let unresolvedKey = "app.jellyfin.tvos.quarantinedLegacyTokens.unresolved"
        seed([json(first), json(second)])
        secrets.values = [legacyKey: "ambiguous", key(second): "tb"]
        secrets.faults.reads = [legacyKey]
        #expect(keys(store.accounts()) == keys([first, second]))
        #expect(try store.remove(second) == "tb")
        #expect(try store.accessToken(for: first) == nil)
        #expect(test.defaults.stringArray(forKey: unresolvedKey) == ["shared"])

        // Readable again, but not yet deletable: from here on the digest has to protect it.
        secrets.faults = .init()
        secrets.faults.removals = [legacyKey]
        #expect(try store.accessToken(for: first) == nil)
        #expect(secrets.values == [legacyKey: "ambiguous"])
        #expect(test.defaults.object(forKey: unresolvedKey) == nil)

        secrets.faults = .init()
        #expect(try store.accessToken(for: first) == nil)
        #expect(secrets.values.isEmpty)
        #expect(test.defaults.object(forKey: "app.jellyfin.tvos.quarantinedLegacyTokens") == nil)

        secrets.values[legacyKey] = "fresh login of an older version"
        #expect(try store.accessToken(for: first) == "fresh login of an older version")
    }

    /// The recorded digest is that of an earlier token, so it cannot recognize the one that is there now.
    @Test func unreadableTokenIsNotJudgedByAnOlderDigest() throws {
        seed([json(first), json(second)])
        secrets.values = [legacyKey: "ambiguous"]
        _ = store.accounts()
        secrets.values = [legacyKey: "changed"]
        secrets.faults.reads = [legacyKey]
        try store.remove(second)
        secrets.faults = .init()
        #expect(try store.accessToken(for: first) == nil)
        #expect(secrets.values.isEmpty)
    }

    /// An entry that turns out to be missing leaves nothing behind that could condemn a later login.
    @Test func unreadableEntryThatIsMissingIsForgotten() throws {
        seed([json(first), json(second)])
        secrets.faults.reads = [legacyKey]
        try store.remove(second)
        secrets.faults = .init()
        #expect(try store.accessToken(for: first) == nil)
        secrets.values[legacyKey] = "fresh login of an older version"
        #expect(try store.accessToken(for: first) == "fresh login of an older version")
    }

    /// The Keychain claims to have deleted the token. Forgetting the digest would hand it to the remaining account.
    @Test func quarantineOutlivesADeletionThatDidNothing() throws {
        let digestsKey = "app.jellyfin.tvos.quarantinedLegacyTokens"
        seed([json(first), json(second)])
        secrets.values = [legacyKey: "ambiguous"]
        _ = store.accounts()
        seed([json(first)])
        secrets.faults.silentRemovals = [legacyKey]
        for _ in 0 ..< 2 {
            #expect(try store.accessToken(for: first) == nil)
            #expect(secrets.values == [legacyKey: "ambiguous"])
            #expect(test.defaults.dictionary(forKey: digestsKey)?.keys.sorted() == ["shared"])
        }
        secrets.faults = .init()
        #expect(try store.accessToken(for: first) == nil)
        #expect(secrets.values.isEmpty && test.defaults.object(forKey: digestsKey) == nil)
    }

    @Test func failedMoveKeepsTheOldTokenAndBlocksItsRival() throws {
        seed([json(first)])
        secrets.values = [legacyKey: "old"]
        secrets.faults.writes = [key(first)]
        #expect(throws: JellyfinStorageError.credentialsNotSaved) { try store.save(second, accessToken: "tb") }
        #expect(keys(store.accounts()) == keys([first]))
        #expect(try store.accessToken(for: first) == "old")
        secrets.faults = .init()
        try store.save(second, accessToken: "tb")
        #expect(secrets.values == [key(first): "old", key(second): "tb"])
    }

    @Test func newLoginReplacesATokenThatCouldNotBeMoved() throws {
        seed([json(first)])
        secrets.values = [legacyKey: "old"]
        secrets.faults.nextWrites = [key(first): 1]
        try store.save(first, accessToken: "fresh")
        #expect(try store.accessToken(for: first) == "fresh")
        #expect(secrets.values == [key(first): "fresh"])
    }

    @Test func newLoginReplacesATokenThatCouldNotBeDeleted() throws {
        seed([json(first)])
        secrets.values = [legacyKey: "old"]
        secrets.faults.removals = [legacyKey]
        #expect(try store.accessToken(for: first) == "old")
        try store.save(first, accessToken: "fresh")
        #expect(try store.accessToken(for: first) == "fresh")
        secrets.faults = .init()
        #expect(try store.accessToken(for: first) == "fresh")
        #expect(secrets.values == [key(first): "fresh"])
    }

    /// The deletion order follows the attempt that chose the token in use, although another one would succeed.
    @Test func failedRemovalKeepsTheTokenInUse() throws {
        seed([json(first)])
        secrets.values = [key(first): "outdated", legacyKey: "in use"]
        secrets.faults.nextWrites = [key(first): 1]
        secrets.faults.removals = [legacyKey]
        #expect(throws: JellyfinStorageError.credentialsNotErased) { try store.remove(first) }
        #expect(try store.accessToken(for: first) == "in use")
        secrets.faults = .init()
        #expect(try store.remove(first) == "in use")
        #expect(secrets.values.isEmpty && store.accounts().isEmpty)
    }

    @Test func outdatedCopyIsErasedBeforeTheTokenInUse() throws {
        seed([json(first)])
        secrets.values = [key(first): "outdated", legacyKey: "in use"]
        secrets.faults.writes = [key(first)]
        secrets.faults.removals = [key(first)]
        #expect(throws: JellyfinStorageError.credentialsNotErased) { try store.remove(first) }
        #expect(try store.accessToken(for: first) == "in use")
    }

    // MARK: - Unreadable Accounts

    @Test func tokenThatMayBelongToAnUnreadableAccountIsNotClaimed() throws {
        let corrupt = #"{"profile":{"id":"shared"}}"#
        seed([corrupt, json(second), json(other)])
        secrets.values = [legacyKey: "old", key(second): "tb"]
        secrets.faults.removals = [legacyKey]
        test.defaults.set("shared", forKey: "app.jellyfin.tvos.currentUserId")
        #expect(keys(store.accounts()) == keys([second, other]))
        #expect(store.currentAccount() == nil)
        #expect(test.defaults.array(forKey: "app.jellyfin.tvos.quarantinedStoredUsers") as? [Data] == [Data(corrupt.utf8)])
        #expect(throws: JellyfinStorageError.ambiguousUserId) { try store.account(uniqueUserId: "shared") }
        #expect(try store.remove(second) == "tb", "does not depend on a token that is not its own")
        #expect(secrets.values == [legacyKey: "old"])
    }
}
