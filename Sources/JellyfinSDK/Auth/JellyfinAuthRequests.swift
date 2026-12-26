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
            [URLQueryItem(name: "secret", value: secret)]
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

    /// The owner of the token. `/Users/{id}` would also describe any other user, so it proves nothing.
    struct CurrentUser: JellyfinRequestType {
        typealias ResponseType = UserDTO
        let path = "/Users/Me"
        let method = HTTPMethod.get
    }

    struct Logout: JellyfinRequestType {
        let path = "/Sessions/Logout"
        let method = HTTPMethod.post
    }
}
