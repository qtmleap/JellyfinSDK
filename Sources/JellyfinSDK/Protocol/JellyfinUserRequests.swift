import Alamofire
import Foundation

/// The endpoints behind the user methods of `JellyfinClient`.
enum JellyfinUserRequests {
    /// `JellyfinUser` as the server writes it.
    struct Profile: Decodable {
        let id: String
        let name: String?
        let primaryImageTag: String?

        private enum CodingKeys: String, CodingKey {
            case id = "Id"
            case name = "Name"
            case primaryImageTag = "PrimaryImageTag"
        }

        var domain: JellyfinUser {
            JellyfinUser(id: id, name: name ?? "", primaryImageTag: primaryImageTag.nonEmpty)
        }
    }

    struct GetCurrentUser: JellyfinRequestType {
        typealias ResponseType = Profile
        let path = "/Users/Me"
        let method = HTTPMethod.get
    }

    struct GetPublicUsers: JellyfinRequestType {
        typealias ResponseType = [Profile]
        let path = "/Users/Public"
        let method = HTTPMethod.get
        let requiresAuth = false
    }

    struct AuthorizeQuickConnect: JellyfinRequestType {
        typealias ResponseType = Bool
        let code: String
        let path = "/QuickConnect/Authorize"
        let method = HTTPMethod.post
        var queryItems: [URLQueryItem] {
            [URLQueryItem(name: "code", value: code)]
        }
    }
}

public extension JellyfinClient {
    /// The user the access token belongs to.
    func currentUser() async throws -> JellyfinUser {
        try await send(JellyfinUserRequests.GetCurrentUser()).domain
    }

    /// The users the server offers on its login screen. Needs no login. Empty when all are hidden.
    func publicUsers() async throws -> [JellyfinUser] {
        try await send(JellyfinUserRequests.GetPublicUsers()).map(\.domain)
    }

    /// Signs another device in as the current user, with the code that device shows.
    /// - Throws: `JellyfinAPIError.quickConnectDisabled`, `.notFound` for a code that is wrong or has expired,
    ///   `.decodingError` when the server does not clearly say that Quick Connect is on, `.cancelled` when the login
    ///   changes before the code is sent, or `.unauthorized` when Quick Connect was turned off in between or the login is
    ///   no longer valid. The server does not tell those two apart, so this alone is not reported as a refused login.
    @discardableResult
    func authorizeQuickConnect(code: String) async throws -> Bool {
        // The user approved the code for this login, so no other one may authorize it.
        let session = session
        // With Quick Connect turned off the server answers 401, as it does for a refused login. Ask first.
        let answer = try await send(JellyfinAuthRequests.QuickConnectEnabled(), as: session)
        guard sessionEpoch == session.epoch else { throw JellyfinAPIError.cancelled }
        guard try JellyfinJSON.decode(Bool.self, from: answer, statusCode: 200, emptyResponseCodes: []) else {
            throw JellyfinAPIError.quickConnectDisabled
        }
        return try await send(
            JellyfinUserRequests.AuthorizeQuickConnect(code: code), as: session, reportsUnauthorized: false,
        )
    }
}
