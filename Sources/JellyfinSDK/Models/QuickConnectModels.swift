import Foundation

/// A pending Quick Connect request. Whoever knows `secret` can sign in once `code` is approved.
public struct QuickConnectSession: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public let secret: String
    /// Shown to the user, who approves it on a device that is already signed in.
    public let code: String
    public let serverURL: URL
    /// When the server created the request, by its own clock. It forgets requests after ten minutes.
    public let dateAdded: Date?

    public init(secret: String, code: String, serverURL: URL, dateAdded: Date? = nil) {
        self.secret = secret
        self.code = code
        self.serverURL = serverURL
        self.dateAdded = dateAdded
    }

    public var description: String {
        "QuickConnectSession(code: \(code), secret: <REDACTED>)"
    }

    public var debugDescription: String {
        description
    }
}

public enum QuickConnectPollStatus: Sendable, Equatable {
    case pending
    case authenticated(AuthenticatedSession)
    /// The server no longer knows the code; request a new one.
    case expired
}

/// Response of `/QuickConnect/Initiate` and `/QuickConnect/Connect`.
struct QuickConnectResultDTO: Decodable {
    let authenticated: Bool?
    let secret: String?
    let code: String?
    let dateAdded: Date?

    private enum CodingKeys: String, CodingKey {
        case authenticated = "Authenticated"
        case secret = "Secret"
        case code = "Code"
        case dateAdded = "DateAdded"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        authenticated = try container.decodeIfPresent(Bool.self, forKey: .authenticated)
        secret = try container.decodeIfPresent(String.self, forKey: .secret)
        code = try container.decodeIfPresent(String.self, forKey: .code)
        // Only informative, so an unusual date must not stop the sign-in.
        dateAdded = try? container.decodeIfPresent(Date.self, forKey: .dateAdded)
    }

    /// The pending request this answers to `Initiate`.
    func session(serverURL: URL) throws -> QuickConnectSession {
        guard let secret = secret.nonEmpty, let code = code.nonEmpty else {
            throw JellyfinAPIError.decodingError(kind: "empty Quick Connect code")
        }
        return QuickConnectSession(secret: secret, code: code, serverURL: serverURL, dateAdded: dateAdded)
    }
}
