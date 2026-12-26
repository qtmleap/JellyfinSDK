import Foundation

/// How logins stored by an app version without this package become `JellyfinCredentialStore` accounts.
///
/// Migrations run whenever the store is used and do nothing once there is nothing left to move. Nothing records them as
/// finished, so one that fails halfway is repeated, and the user stays signed in with the old token meanwhile.
public enum JellyfinLegacyMigration: Sendable {
    case none
    case singleAccount(JellyfinSingleAccountMigration)
    case rawUserIdTokens(JellyfinRawUserIdMigration)
}

/// For apps that stored one login under fixed keys.
public struct JellyfinSingleAccountMigration: Sendable {
    let tokenKey: String
    let metadataKeys: [String]
    let account: @Sendable (UserDefaults) -> JellyfinAccount?

    /// - Parameters:
    ///   - tokenKey: The old Keychain key of the access token.
    ///   - metadataKeys: The old `UserDefaults` keys to delete afterwards. Without them, `account` must return `nil`;
    ///     otherwise the account would come back after signing out.
    ///   - account: Reads the old login.
    public init(
        tokenKey: String,
        metadataKeys: [String],
        account: @escaping @Sendable (UserDefaults) -> JellyfinAccount?,
    ) {
        self.tokenKey = tokenKey
        self.metadataKeys = metadataKeys
        self.account = account
    }

    /// Keeps `server.url`, which also fills in the login screen, and `device.id`.
    static let musicfin = JellyfinSingleAccountMigration(
        tokenKey: "auth.accessToken",
        metadataKeys: ["auth.userId", "auth.userName"],
        account: { defaults in
            guard let serverURL = defaults.string(forKey: "server.url").flatMap(URL.init(string:)),
                  let userId = defaults.string(forKey: "auth.userId").nonEmpty
            else { return nil }
            let username = defaults.string(forKey: "auth.userName") ?? ""
            return JellyfinAccount(serverURL: serverURL, userId: userId, username: username)
        },
    )

    /// Takes every value over unchanged: the app finds the books of an account by its server ID, user ID and server URL.
    static let shiori = JellyfinSingleAccountMigration(
        tokenKey: "shiori.jellyfin.accessToken",
        metadataKeys: ["shiori.jellyfin.session"],
        account: { defaults in
            struct Session: Decodable {
                let serverURL: String
                let serverName: String
                let serverId: String
                let userId: String
                let username: String
            }
            guard let data = defaults.data(forKey: "shiori.jellyfin.session"),
                  let session = try? JSONDecoder().decode(Session.self, from: data),
                  let serverURL = URL(string: session.serverURL)
            else { return nil }
            return JellyfinAccount(
                serverURL: serverURL,
                serverId: session.serverId,
                serverName: session.serverName,
                userId: session.userId,
                username: session.username,
            )
        },
    )
}

/// For apps that named token entries after the user ID alone (`token:<userId>`), which does not tell servers apart.
public struct JellyfinRawUserIdMigration: Sendable {
    /// Digests of old tokens that must never be given to an account, by user ID.
    let quarantinedTokensKey: String
    /// User IDs whose old token could not be read when it became ambiguous or obsolete, so that it has no digest yet.
    var unresolvedUserIdsKey: String {
        quarantinedTokensKey + ".unresolved"
    }

    /// The old pointer to the active account. Still written, so that an older app version finds it.
    let currentUserIdKey: String

    public init(quarantinedTokensKey: String, currentUserIdKey: String) {
        self.quarantinedTokensKey = quarantinedTokensKey
        self.currentUserIdKey = currentUserIdKey
    }

    static let kotatsu = JellyfinRawUserIdMigration(
        quarantinedTokensKey: "app.jellyfin.tvos.quarantinedLegacyTokens",
        currentUserIdKey: "app.jellyfin.tvos.currentUserId",
    )
}

/// Where and how a `JellyfinCredentialStore` keeps its accounts in `UserDefaults`.
public struct JellyfinCredentialStoreConfiguration: Sendable {
    let accountsKey: String
    let currentAccountKey: String
    let quarantinedAccountsKey: String
    /// Digest of an old single-account token that was moved but not yet deleted, by `accountKey`.
    let movedLegacyTokenKey: String
    let format: JellyfinAccountFormat
    let migration: JellyfinLegacyMigration

    /// - Parameter keyPrefix: Must never change once the app is released.
    public init(keyPrefix: String = "jellyfin.sdk", migration: JellyfinLegacyMigration = .none) {
        accountsKey = keyPrefix + ".accounts"
        currentAccountKey = keyPrefix + ".currentAccountKey"
        quarantinedAccountsKey = keyPrefix + ".quarantinedAccounts"
        movedLegacyTokenKey = keyPrefix + ".movedLegacyToken"
        format = .canonical
        self.migration = migration
    }

    private init(kotatsuPrefix prefix: String) {
        accountsKey = prefix + ".storedUsers"
        currentAccountKey = prefix + ".currentAccountKey"
        quarantinedAccountsKey = prefix + ".quarantinedStoredUsers"
        movedLegacyTokenKey = prefix + ".movedLegacyToken"
        format = .kotatsu
        migration = .rawUserIdTokens(.kotatsu)
    }

    /// Reads and writes Kotatsu's own keys and format in place, so that older versions of the app keep working too.
    public static let kotatsu = JellyfinCredentialStoreConfiguration(kotatsuPrefix: "app.jellyfin.tvos")
    public static let musicfin = JellyfinCredentialStoreConfiguration(migration: .singleAccount(.musicfin))
    public static let shiori = JellyfinCredentialStoreConfiguration(migration: .singleAccount(.shiori))
}
