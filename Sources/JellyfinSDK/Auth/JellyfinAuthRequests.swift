import Alamofire
import Foundation

/// The endpoints behind `JellyfinAuthService`.
enum JellyfinAuthRequests {
    struct PublicInfo: JellyfinRequestType {
        typealias ResponseType = PublicServerInfoDTO
        let path = "/System/Info/Public"
        let method = HTTPMethod.get
        let requiresAuth = false
    }

    struct AuthenticateByName: JellyfinRequestType {
        typealias ResponseType = AuthenticationResultDTO

        struct Payload: Encodable {
            let username: String
            let password: String

            private enum CodingKeys: String, CodingKey {
                case username = "Username"
                case password = "Pw"
            }
        }

        let payload: Payload
        let path = "/Users/AuthenticateByName"
        let method = HTTPMethod.post
        let requiresAuth = false
        var body: JellyfinRequestBody {
            .encodable(payload)
        }
    }

    /// Answers with a bare `true` or `false`.
    struct QuickConnectEnabled: JellyfinRequestType {
        typealias ResponseType = Data
        let path = "/QuickConnect/Enabled"
        let method = HTTPMethod.get
        let requiresAuth = false
    }

    struct InitiateQuickConnect: JellyfinRequestType {
        typealias ResponseType = QuickConnectResultDTO
        let path = "/QuickConnect/Initiate"
        let method = HTTPMethod.post
        let requiresAuth = false
    }

    struct PollQuickConnect: JellyfinRequestType {
        typealias ResponseType = QuickConnectResultDTO
        let secret: String
        let path = "/QuickConnect/Connect"
        let method = HTTPMethod.get
        let requiresAuth = false
        var queryItems: [URLQueryItem] {
            [URLQueryItem(name: "Secret", value: secret)]
        }
    }

    struct AuthenticateWithQuickConnect: JellyfinRequestType {
        typealias ResponseType = AuthenticationResultDTO

        struct Payload: Encodable {
            let secret: String

            private enum CodingKeys: String, CodingKey {
                case secret = "Secret"
            }
        }

        let payload: Payload
        let path = "/Users/AuthenticateWithQuickConnect"
        let method = HTTPMethod.post
        let requiresAuth = false
        var body: JellyfinRequestBody {
            .encodable(payload)
        }
    }

    struct User: JellyfinRequestType {
        typealias ResponseType = UserDTO
        let path: String
        let method = HTTPMethod.get

        init(userId: String) throws {
            path = try JellyfinPath.build("Users", userId)
        }
    }

    struct Logout: JellyfinRequestType {
        let path = "/Sessions/Logout"
        let method = HTTPMethod.post
    }
}
