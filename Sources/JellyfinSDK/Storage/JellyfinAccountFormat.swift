import Foundation

/// The JSON of one stored account.
enum JellyfinAccountFormat {
    /// `JellyfinAccount` as it is.
    case canonical
    /// Kotatsu's `StoredUser`: a `profile` and a `server` object.
    case kotatsu

    /// A stored account together with its JSON, whose unknown fields must survive an update.
    struct Row {
        var account: JellyfinAccount
        var json: [String: Any] = [:]
    }

    /// Returns `nil` when `element` is not a readable account.
    func row(from element: Any) -> Row? {
        guard let json = element as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: json) else {
            return nil
        }
        let account = switch self {
            case .canonical: try? JSONDecoder().decode(JellyfinAccount.self, from: data)
            case .kotatsu: try? JSONDecoder().decode(KotatsuRow.self, from: data).account
        }
        return account.map { Row(account: $0, json: json) }
    }

    func json(for row: Row) throws -> [String: Any] {
        switch self {
            case .canonical:
                let data = try JSONEncoder().encode(row.account)
                return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            case .kotatsu:
                return KotatsuRow.json(for: row.account, updating: row.json)
        }
    }

    /// The user ID in an account that cannot be read as a whole.
    func userId(inUnreadable data: Data) -> String? {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return switch self {
            case .canonical: json?["userId"] as? String
            case .kotatsu: (json?["profile"] as? [String: Any])?["id"] as? String
        }
    }
}

private struct KotatsuRow: Decodable {
    struct Profile: Decodable {
        let id: String
        let name: String
        let primaryImageURL: URL?
    }

    struct Server: Decodable {
        let id: String
        let name: String
        let url: URL
    }

    let profile: Profile
    let server: Server

    var account: JellyfinAccount {
        JellyfinAccount(
            serverURL: server.url,
            serverId: server.id.isEmpty ? nil : server.id,
            serverName: server.name.isEmpty ? nil : server.name,
            userId: profile.id,
            username: profile.name,
            primaryImageTag: Self.imageTag(in: profile.primaryImageURL?.absoluteString),
        )
    }

    /// Writes every field older app versions require. Fields `JellyfinAccount` does not know, such as
    /// `hasParentalControls`, keep their value.
    static func json(for account: JellyfinAccount, updating old: [String: Any]) -> [String: Any] {
        var profile = old["profile"] as? [String: Any] ?? ["hasParentalControls": false]
        var server = old["server"] as? [String: Any] ?? [:]
        profile["id"] = account.userId
        profile["name"] = account.username
        profile["serverId"] = profile["serverId"] ?? account.serverId ?? ""
        if imageTag(in: profile["primaryImageURL"] as? String) != account.primaryImageTag {
            profile["primaryImageURL"] = account.primaryImageTag.flatMap { tag in
                JellyfinImageURLBuilder(serverURL: account.serverURL)
                    .userImage(userId: account.userId, tag: tag, quality: 90)?.absoluteString
            }
        }
        server["id"] = account.serverId ?? ""
        server["name"] = account.serverName ?? ""
        server["url"] = account.serverURL.absoluteString
        return old.merging(["profile": profile, "server": server]) { _, new in new }
    }

    private static func imageTag(in url: String?) -> String? {
        url.flatMap(URLComponents.init(string:))?.queryItems?.first { $0.name == "tag" }?.value
    }
}
