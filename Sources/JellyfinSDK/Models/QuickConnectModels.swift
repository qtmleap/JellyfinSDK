import Foundation

/// A pending Quick Connect request. Whoever knows `secret` can sign in once `code` is approved.
public struct QuickConnectSession: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public let secret: String
    /// Shown to the user, who approves it on a device that is already signed in.
    public let code: String
    public let serverURL: URL

    public init(secret: String, code: String, serverURL: URL) {
        self.secret = secret
        self.code = code
        self.serverURL = serverURL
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
    let secret: String
    let code: String

    private enum CodingKeys: String, CodingKey {
        case authenticated = "Authenticated"
        case secret = "Secret"
        case code = "Code"
    }
}
