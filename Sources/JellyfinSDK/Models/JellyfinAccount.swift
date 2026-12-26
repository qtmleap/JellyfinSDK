import CryptoKit
import Foundation

public struct JellyfinUser: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let primaryImageTag: String?

    public init(id: String, name: String, primaryImageTag: String? = nil) {
        self.id = id
        self.name = name
        self.primaryImageTag = primaryImageTag
    }
}

/// One user on one server endpoint, without its credential.
public struct JellyfinAccount: Codable, Sendable, Equatable, Identifiable {
    public var id: String {
        accountKey
    }

    /// Stable local identity: SHA-256 (hex) of the server's `ServerScope.connectionKey(for:)`, a newline and the raw
    /// user ID. The Keychain entry of the token is named after it, so its derivation must never change.
    public let accountKey: String
    public let serverURL: URL
    /// Missing for accounts migrated from an app that did not store it.
    public let serverId: String?
    public let serverName: String?
    public let userId: String
    public let username: String
    public let primaryImageTag: String?

    public init(
        serverURL: URL,
        serverId: String? = nil,
        serverName: String? = nil,
        userId: String,
        username: String,
        primaryImageTag: String? = nil,
    ) {
        accountKey = Self.accountKey(serverURL: serverURL, userId: userId)
        self.serverURL = serverURL
        self.serverId = serverId
        self.serverName = serverName
        self.userId = userId
        self.username = username
        self.primaryImageTag = primaryImageTag
    }

    /// Derives `accountKey` again, so that a stored value can never point at another account's token.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            serverURL: container.decode(URL.self, forKey: .serverURL),
            serverId: container.decodeIfPresent(String.self, forKey: .serverId),
            serverName: container.decodeIfPresent(String.self, forKey: .serverName),
            userId: container.decode(String.self, forKey: .userId),
            username: container.decode(String.self, forKey: .username),
            primaryImageTag: container.decodeIfPresent(String.self, forKey: .primaryImageTag),
        )
    }

    public static func accountKey(serverURL: URL, userId: String) -> String {
        sha256Hex(ServerScope.connectionKey(for: serverURL) + "\n" + userId)
    }

    /// This account with the profile the server reported. `user` must be the same user. `serverInfo` only fills in what is
    /// missing.
    func updating(with user: JellyfinUser, serverInfo: PublicServerInfo?) -> JellyfinAccount {
        JellyfinAccount(
            serverURL: serverURL,
            serverId: serverId ?? serverInfo?.id,
            serverName: serverName ?? serverInfo?.serverName,
            userId: userId,
            username: user.name,
            primaryImageTag: user.primaryImageTag,
        )
    }

    static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// A login the server accepted. Holds the access token, so it must be neither logged nor stored as it is.
public struct AuthenticatedSession: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public let account: JellyfinAccount
    public let accessToken: String
    public let serverInfo: PublicServerInfo?
    /// The server's name for this login, which remote control and capability reports refer to.
    public let sessionId: String?

    public init(
        account: JellyfinAccount,
        accessToken: String,
        serverInfo: PublicServerInfo? = nil,
        sessionId: String? = nil,
    ) {
        self.account = account
        self.accessToken = accessToken
        self.serverInfo = serverInfo
        self.sessionId = sessionId
    }

    public var description: String {
        "AuthenticatedSession(accountKey: \(account.accountKey), accessToken: <REDACTED>)"
    }

    public var debugDescription: String {
        description
    }
}

// MARK: - Wire format

struct UserDTO: Decodable {
    let id: String
    let name: String?
    let primaryImageTag: String?

    private enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case primaryImageTag = "PrimaryImageTag"
    }

    /// - Parameter fallbackName: For a server that leaves the name out.
    func domain(fallbackName: String) -> JellyfinUser {
        JellyfinUser(id: id, name: name.nonEmpty ?? fallbackName, primaryImageTag: primaryImageTag.nonEmpty)
    }
}

/// Response of `AuthenticateByName` and `AuthenticateWithQuickConnect`.
struct AuthenticationResultDTO: Decodable {
    private struct SessionInfo: Decodable {
        let id: String?

        private enum CodingKeys: String, CodingKey {
            case id = "Id"
        }
    }

    let user: UserDTO
    let accessToken: String
    let serverId: String?
    let sessionId: String?

    private enum CodingKeys: String, CodingKey {
        case user = "User"
        case accessToken = "AccessToken"
        case serverId = "ServerId"
        case sessionInfo = "SessionInfo"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        user = try container.decode(UserDTO.self, forKey: .user)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        serverId = try container.decodeIfPresent(String.self, forKey: .serverId)
        // Useful but not needed to sign in.
        sessionId = (try? container.decodeIfPresent(SessionInfo.self, forKey: .sessionInfo))?.id.nonEmpty
    }

    /// - Parameter username: What the user signed in with, if known. Used when the server leaves the name out.
    func session(serverURL: URL, serverInfo: PublicServerInfo?, username: String? = nil) throws -> AuthenticatedSession {
        guard !accessToken.isEmpty, !user.id.isEmpty else {
            throw JellyfinAPIError.decodingError(kind: "empty credentials")
        }
        let user = user.domain(fallbackName: username.nonEmpty ?? user.id)
        let account = JellyfinAccount(
            serverURL: serverURL,
            serverId: serverId.nonEmpty ?? serverInfo?.id,
            serverName: serverInfo?.serverName,
            userId: user.id,
            username: user.name,
            primaryImageTag: user.primaryImageTag,
        )
        return AuthenticatedSession(
            account: account, accessToken: accessToken, serverInfo: serverInfo, sessionId: sessionId,
        )
    }
}
