import Foundation

/// The accounts stored on this device: profiles in `UserDefaults`, access tokens in a `JellyfinSecretStore` under
/// `token:<accountKey>`.
///
/// Every operation runs as one transaction under a process-wide lock, because several stores may share the same
/// defaults. Reading a token can throw, for example while the device is locked; that never means "signed out".
public final class JellyfinCredentialStore: @unchecked Sendable {
    private static let lock = NSRecursiveLock()

    let configuration: JellyfinCredentialStoreConfiguration
    let secrets: any JellyfinSecretStore
    /// Thread-safe, though not marked as such.
    let defaults: UserDefaults
    /// Whether a leftover token of a finished single-account migration was deleted. Guarded by the lock.
    var hasDeletedLeftoverToken = false

    public init(
        configuration: JellyfinCredentialStoreConfiguration = .init(),
        secrets: any JellyfinSecretStore,
        defaults: UserDefaults = .standard,
    ) {
        self.configuration = configuration
        self.secrets = secrets
        self.defaults = defaults
    }

    func transaction<T>(_ body: () throws -> T) rethrows -> T {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return try body()
    }

    static func tokenKey(_ account: JellyfinAccount) -> String {
        "token:\(account.accountKey)"
    }

    // MARK: - Accounts

    public func accounts() -> [JellyfinAccount] {
        transaction { accounts(after: migrate()) }
    }

    private func accounts(after migration: MigrationOutcome) -> [JellyfinAccount] {
        let stored = loadRows().map(\.account)
        guard let pending = migration.pendingAccount, !stored.contains(where: { $0.id == pending.id }) else {
            return stored
        }
        return stored + [pending]
    }

    public func account(forKey accountKey: String) -> JellyfinAccount? {
        accounts().first { $0.accountKey == accountKey }
    }

    /// For callers that only know the server's user ID.
    /// - Throws: `JellyfinStorageError.ambiguousUserId` when it could mean more than one account.
    public func account(uniqueUserId userId: String) throws -> JellyfinAccount? {
        try transaction {
            let all = accounts()
            guard userIdCounts(all)[userId] ?? 0 <= 1 else { throw JellyfinStorageError.ambiguousUserId }
            return all.first { $0.userId == userId }
        }
    }

    /// Stores an account and its token, replacing an earlier login of the same account. Changes nothing when it throws.
    public func save(_ account: JellyfinAccount, accessToken: String) throws {
        try transaction {
            let migration = migrate()
            var rows = loadRows()
            let index = rows.firstIndex { $0.account.id == account.id }
            // With a second account of this user ID, an old token that could not be moved yet would lose its owner.
            let isBlocked = legacyTokenKey(for: account).map(migration.unresolvedLegacyKeys.contains) ?? false
            guard index != nil || !isBlocked else { throw JellyfinStorageError.credentialsNotSaved }
            do {
                try secrets.set(accessToken, forKey: Self.tokenKey(account))
            } catch {
                throw JellyfinStorageError.credentialsNotSaved
            }
            discardLegacyToken(supersededBy: account)
            if let index {
                rows[index].account = account
            } else {
                rows.append(.init(account: account))
            }
            saveRows(rows)
        }
    }

    /// Replaces the stored name and avatar. Does nothing when the account is no longer stored.
    func updateProfile(of account: JellyfinAccount, with user: JellyfinUser, serverInfo: PublicServerInfo? = nil) {
        transaction {
            var rows = loadRows()
            // The server accepts and returns IDs in any case. The stored one stays, because it names the token.
            guard user.id.caseInsensitiveCompare(account.userId) == .orderedSame,
                  let index = rows.firstIndex(where: { $0.account.id == account.id })
            else { return }
            rows[index].account = rows[index].account.updating(with: user, serverInfo: serverInfo)
            saveRows(rows)
        }
    }

    /// Erases exactly this account and its token.
    /// - Returns: The erased token, to end its session on the server.
    /// - Throws: When the token may still be stored. The account then stays stored and usable.
    @discardableResult
    public func remove(_ account: JellyfinAccount) throws -> String? {
        try transaction {
            let migration = migrate()
            guard accounts(after: migration).contains(where: { $0.id == account.id }) else {
                try secrets.erase(Self.tokenKey(account))
                return nil
            }
            // Migrating again could succeed this time and change which copy is in use, so the token and the order below
            // share one outcome. The copy in use goes last: a failure must not leave the account without a token.
            let token = try accessToken(for: account, after: migration)
            var keys = [Self.tokenKey(account)]
            let legacyKey = removableLegacyTokenKey(for: account)
            if let legacyKey {
                keys.insert(legacyKey, at: migration.unmigrated[account.id] == nil ? 0 : 1)
            }
            for key in keys {
                try secrets.erase(key)
            }
            if legacyKey != nil { forgetLegacyLogin() }
            saveRows(loadRows().filter { $0.account.id != account.id })
            if defaults.string(forKey: configuration.currentAccountKey) == account.id { clearCurrent() }
            return token
        }
    }

    // MARK: - Tokens

    /// - Returns: `nil` when no token is stored.
    /// - Throws: When that cannot be determined.
    public func accessToken(for account: JellyfinAccount) throws -> String? {
        try transaction { try accessToken(for: account, after: migrate()) }
    }

    private func accessToken(for account: JellyfinAccount, after migration: MigrationOutcome) throws -> String? {
        if let legacyKey = migration.unmigrated[account.id], let token = try secrets.string(forKey: legacyKey) {
            return token
        }
        if let token = try secrets.string(forKey: Self.tokenKey(account)) { return token }
        return try migration.unreadable[account.id].flatMap { try secrets.string(forKey: $0) }
    }

    // MARK: - Current Account

    /// The account to sign in with at launch.
    public func currentAccount() -> JellyfinAccount? {
        transaction {
            let migration = migrate()
            guard let key = defaults.string(forKey: configuration.currentAccountKey) else {
                return migration.pendingAccount
            }
            return accounts(after: migration).first { $0.id == key }
        }
    }

    public var currentAccountKey: String? {
        currentAccount()?.accountKey
    }

    public func setCurrent(_ account: JellyfinAccount) {
        transaction {
            defaults.set(account.accountKey, forKey: configuration.currentAccountKey)
            if case let .rawUserIdTokens(migration) = configuration.migration {
                defaults.set(account.userId, forKey: migration.currentUserIdKey)
            }
        }
    }

    public func clearCurrent() {
        transaction {
            defaults.removeObject(forKey: configuration.currentAccountKey)
            if case let .rawUserIdTokens(migration) = configuration.migration {
                defaults.removeObject(forKey: migration.currentUserIdKey)
            }
        }
    }
}
