import Foundation

extension JellyfinCredentialStore {
    /// What a migration could not finish. Keyed by `accountKey`; the values are old Keychain keys.
    struct MigrationOutcome {
        /// The old token could not be copied and is the one in use.
        var unmigrated: [String: String] = [:]
        /// It is unknown whether there is an old token.
        var unreadable: [String: String] = [:]
        /// An account that so far exists only in the old format.
        var pendingAccount: JellyfinAccount?

        var unresolvedLegacyKeys: Set<String> {
            Set(unmigrated.values).union(unreadable.values)
        }
    }

    /// Moves what is left of the old logins. Call it once per transaction.
    func migrate() -> MigrationOutcome {
        switch configuration.migration {
            case .none: MigrationOutcome()
            case let .singleAccount(migration): migrateSingleAccount(migration)
            case let .rawUserIdTokens(migration): migrateRawUserIdTokens(migration)
        }
    }

    /// Writes a token and reads it back.
    private func copyToken(_ token: String, to key: String) -> Bool {
        if (try? secrets.string(forKey: key)) == token { return true }
        return (try? secrets.set(token, forKey: key)) != nil && (try? secrets.string(forKey: key)) == token
    }

    // MARK: - Raw User ID Tokens

    private static func rawUserIdTokenKey(_ userId: String) -> String {
        "token:\(userId)"
    }

    /// The old entry that a second account with the same user ID would make ambiguous.
    func legacyTokenKey(for account: JellyfinAccount) -> String? {
        guard case .rawUserIdTokens = configuration.migration else { return nil }
        return Self.rawUserIdTokenKey(account.userId)
    }

    private func quarantinedDigests(_ migration: JellyfinRawUserIdMigration) -> [String: String] {
        defaults.dictionary(forKey: migration.quarantinedTokensKey) as? [String: String] ?? [:]
    }

    private func setQuarantinedDigests(_ digests: [String: String], _ migration: JellyfinRawUserIdMigration) {
        if digests.isEmpty {
            defaults.removeObject(forKey: migration.quarantinedTokensKey)
        } else {
            defaults.set(digests, forKey: migration.quarantinedTokensKey)
        }
    }

    private func unresolvedUserIds(_ migration: JellyfinRawUserIdMigration) -> Set<String> {
        Set(defaults.stringArray(forKey: migration.unresolvedUserIdsKey) ?? [])
    }

    private func setUnresolvedUserIds(_ userIds: Set<String>, _ migration: JellyfinRawUserIdMigration) {
        if userIds.isEmpty {
            defaults.removeObject(forKey: migration.unresolvedUserIdsKey)
        } else {
            defaults.set(userIds.sorted(), forKey: migration.unresolvedUserIdsKey)
        }
    }

    /// Moves each old token whose owner is certain. When both tokens exist, the old one is newer: an older app version
    /// signed in again.
    ///
    /// A token seen while several accounts share its user ID belongs to nobody. Its digest is recorded, and once the user
    /// ID is unique again exactly that token is deleted, never handed to the remaining account. If it could not be read,
    /// the user ID is recorded instead, and whatever token is found there later counts as that one. The same goes for a
    /// token that a new login replaced.
    private func migrateRawUserIdTokens(_ migration: JellyfinRawUserIdMigration) -> MigrationOutcome {
        let accounts = loadRows().map(\.account)
        let counts = userIdCounts(accounts)
        updateQuarantine(migration, userIdCounts: counts)

        var outcome = MigrationOutcome()
        // Not reported as unreadable, because the store would then try the old token for the account.
        let quarantined = unresolvedUserIds(migration).union(quarantinedDigests(migration).keys)
        for account in accounts where counts[account.userId] == 1 && !quarantined.contains(account.userId) {
            let legacyKey = Self.rawUserIdTokenKey(account.userId)
            do {
                guard let token = try secrets.string(forKey: legacyKey) else { continue }
                guard copyToken(token, to: Self.tokenKey(account)) else {
                    outcome.unmigrated[account.id] = legacyKey
                    continue
                }
                consume(token, of: account.userId, migration)
            } catch {
                outcome.unreadable[account.id] = legacyKey
            }
        }
        migrateCurrentUserId(migration, accounts: accounts, userIdCounts: counts)
        return outcome
    }

    private func migrateCurrentUserId(
        _ migration: JellyfinRawUserIdMigration,
        accounts: [JellyfinAccount],
        userIdCounts counts: [String: Int],
    ) {
        guard defaults.string(forKey: configuration.currentAccountKey) == nil,
              let userId = defaults.string(forKey: migration.currentUserIdKey), counts[userId] == 1,
              let account = accounts.first(where: { $0.userId == userId })
        else { return }
        defaults.set(account.accountKey, forKey: configuration.currentAccountKey)
    }

    private func updateQuarantine(_ migration: JellyfinRawUserIdMigration, userIdCounts counts: [String: Int]) {
        let original = quarantinedDigests(migration)
        var digests = original
        let originallyUnresolved = unresolvedUserIds(migration)
        var unresolved = originallyUnresolved
        for userId in originallyUnresolved.union(counts.filter { $0.value > 1 }.keys) {
            do {
                if let token = try secrets.string(forKey: Self.rawUserIdTokenKey(userId)) {
                    digests[userId] = JellyfinAccount.sha256Hex(token)
                }
                unresolved.remove(userId)
            } catch {
                // An earlier digest does not help: the token may have changed since.
                unresolved.insert(userId)
            }
        }
        for (userId, digest) in digests where counts[userId] ?? 0 <= 1 {
            let key = Self.rawUserIdTokenKey(userId)
            do {
                if let token = try secrets.string(forKey: key), JellyfinAccount.sha256Hex(token) == digest {
                    try secrets.erase(key)
                }
                digests[userId] = nil
            } catch {
                // Keep the record until the token is certainly gone.
                continue
            }
        }
        if digests != original { setQuarantinedDigests(digests, migration) }
        // Last, so that being stopped halfway leaves at least one of the two records.
        if unresolved != originallyUnresolved { setUnresolvedUserIds(unresolved, migration) }
    }

    /// Records the token as used up before deleting it, so that a failed deletion can never let it replace a later login.
    private func consume(_ token: String, of userId: String, _ migration: JellyfinRawUserIdMigration) {
        var digests = quarantinedDigests(migration)
        digests[userId] = JellyfinAccount.sha256Hex(token)
        setQuarantinedDigests(digests, migration)
        try? secrets.remove(Self.rawUserIdTokenKey(userId))
    }

    // MARK: - Single Account

    /// An old token that was moved but may still exist, because deleting it failed.
    private struct MovedToken {
        let accountKey: String
        let digest: String
    }

    private var movedToken: MovedToken? {
        let record = defaults.dictionary(forKey: configuration.movedLegacyTokenKey) as? [String: String]
        return record?.first.map { MovedToken(accountKey: $0.key, digest: $0.value) }
    }

    /// Moves the old login and makes it the current one. Old metadata next to a token is the latest login, written by an
    /// older app version, unless `movedToken` says that exactly this token was moved before. Then only its deletion is
    /// repeated: the account may have a newer token by now, and another account may be the current one.
    private func migrateSingleAccount(_ migration: JellyfinSingleAccountMigration) -> MigrationOutcome {
        guard let account = migration.account(defaults) else {
            deleteLeftoverToken(migration)
            return MigrationOutcome()
        }
        let moved = movedToken
        let token: String?
        do {
            let oldToken = try secrets.string(forKey: migration.tokenKey)
            if let moved, oldToken.map({ JellyfinAccount.sha256Hex($0) == moved.digest }) ?? true {
                finish(migration)
                return MigrationOutcome()
            }
            // The old token is gone if the app was stopped before its other changes reached the disk.
            token = try oldToken ?? secrets.string(forKey: Self.tokenKey(account))
        } catch {
            // After a move, the metadata most likely describes a login that is already stored.
            return MigrationOutcome(
                unreadable: [account.id: migration.tokenKey], pendingAccount: moved == nil ? account : nil,
            )
        }
        guard let token else { return MigrationOutcome() }

        // Without a current account, being stopped halfway leaves nothing but the old login.
        let previous = defaults.string(forKey: configuration.currentAccountKey)
        defaults.removeObject(forKey: configuration.currentAccountKey)
        guard copyToken(token, to: Self.tokenKey(account)) else {
            if let previous { defaults.set(previous, forKey: configuration.currentAccountKey) }
            return MigrationOutcome(unmigrated: [account.id: migration.tokenKey], pendingAccount: account)
        }
        saveRows(loadRows().filter { $0.account.id != account.id } + [.init(account: account)])
        defaults.set(account.accountKey, forKey: configuration.currentAccountKey)
        recordMovedToken(token, of: account)
        finish(migration)
        return MigrationOutcome()
    }

    private func recordMovedToken(_ token: String, of account: JellyfinAccount) {
        defaults.set([account.accountKey: JellyfinAccount.sha256Hex(token)], forKey: configuration.movedLegacyTokenKey)
    }

    /// Ends the old login of an account that just got a new token. The old token counts as moved before it is deleted, so
    /// that a failed deletion is repeated and can never let it replace the new one.
    private func supersedeLegacyLogin(of account: JellyfinAccount, _ migration: JellyfinSingleAccountMigration) {
        do {
            guard let token = try secrets.string(forKey: migration.tokenKey) else {
                hasDeletedLeftoverToken = true
                forgetLegacyLogin()
                return
            }
            recordMovedToken(token, of: account)
            finish(migration)
        } catch {
            // The token cannot be recorded, and next to its metadata it would later pass for the latest login. Without
            // the metadata it is only ever deleted.
            migration.metadataKeys.forEach(defaults.removeObject)
            hasDeletedLeftoverToken = false
        }
    }

    /// Deletes what is left of a login that was moved. The metadata stays until the token is certainly gone, so that this
    /// is repeated.
    private func finish(_ migration: JellyfinSingleAccountMigration) {
        hasDeletedLeftoverToken = (try? secrets.erase(migration.tokenKey)) != nil
        if hasDeletedLeftoverToken { forgetLegacyLogin() }
    }

    /// Tries again to delete an old token that a new login replaced. Without a stored account it was never moved, and is
    /// left alone.
    private func deleteLeftoverToken(_ migration: JellyfinSingleAccountMigration) {
        guard !hasDeletedLeftoverToken, !loadRows().isEmpty else { return }
        finish(migration)
    }

    // MARK: - Saving and Removing

    /// A new login replaces any old token of the same account, also one that could not be moved or deleted.
    func discardLegacyToken(supersededBy account: JellyfinAccount) {
        switch configuration.migration {
            case .none:
                break
            case let .singleAccount(migration):
                if migration.account(defaults)?.id == account.id {
                    supersedeLegacyLogin(of: account, migration)
                } else {
                    hasDeletedLeftoverToken = false
                }
            case let .rawUserIdTokens(migration):
                do {
                    if let token = try secrets.string(forKey: Self.rawUserIdTokenKey(account.userId)) {
                        consume(token, of: account.userId, migration)
                    }
                } catch {
                    // Without its digest, the old token would later pass for a newer login. Record the user ID instead.
                    setUnresolvedUserIds(unresolvedUserIds(migration).union([account.userId]), migration)
                }
        }
    }

    /// The old entry to erase together with `account`; `nil` when it may belong to another account.
    func removableLegacyTokenKey(for account: JellyfinAccount) -> String? {
        switch configuration.migration {
            case .none:
                return nil
            case let .singleAccount(migration):
                // The metadata of a moved token can have changed since: "server.url" is not only used by the old login.
                if let moved = movedToken {
                    let token = try? secrets.string(forKey: migration.tokenKey)
                    if token.map({ JellyfinAccount.sha256Hex($0) == moved.digest }) ?? true {
                        return moved.accountKey == account.id ? migration.tokenKey : nil
                    }
                }
                let owner = migration.account(defaults)
                return owner == nil || owner?.id == account.id ? migration.tokenKey : nil
            case .rawUserIdTokens:
                let counts = userIdCounts(loadRows().map(\.account))
                return counts[account.userId] == 1 ? Self.rawUserIdTokenKey(account.userId) : nil
        }
    }

    /// Call it only once the old token is certainly gone.
    func forgetLegacyLogin() {
        guard case let .singleAccount(migration) = configuration.migration else { return }
        migration.metadataKeys.forEach(defaults.removeObject)
        defaults.removeObject(forKey: configuration.movedLegacyTokenKey)
    }
}
