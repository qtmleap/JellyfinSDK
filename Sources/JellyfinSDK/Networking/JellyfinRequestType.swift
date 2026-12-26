import Alamofire
import Foundation

/// Response of endpoints whose body does not matter, such as `POST /Sessions/Playing`.
public struct JellyfinEmptyResponse: Decodable, Sendable, Equatable {
    public init() {}
    public init(from _: any Decoder) throws {}
}

public enum JellyfinRequestBody: Sendable {
    case none
    case encodable(any Encodable & Sendable)
    /// For payloads that are not `Encodable`, such as a `DeviceProfile` built as a dictionary.
    case rawJSON(Data)

    /// - Throws: `JellyfinRequestError.invalidBody` when `object` is not valid JSON.
    public static func json(_ object: [String: Any]) throws -> JellyfinRequestBody {
        guard JSONSerialization.isValidJSONObject(object) else { throw JellyfinRequestError.invalidBody }
        return try .rawJSON(JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
    }
}

/// One REST endpoint and the type of its response. Send it with `JellyfinClient.send(_:)`.
///
/// Group an app's own endpoints in a namespace (`enum MusicfinRequests {}`) and expose them as an extension of
/// `JellyfinClient`. Import Alamofire there too, for `HTTPMethod`. `Data` as `ResponseType` returns the body as it is.
public protocol JellyfinRequestType: Sendable {
    associatedtype ResponseType: Decodable & Sendable = JellyfinEmptyResponse
    var method: HTTPMethod { get }
    /// Percent-encoded and relative to the server's base URL. Use `JellyfinPath` for every ID in it.
    var path: String { get }
    /// Not encoded. Sent sorted by name.
    var queryItems: [URLQueryItem] { get }
    var body: JellyfinRequestBody { get }
    /// Extra headers. The authentication headers cannot be replaced.
    var headers: HTTPHeaders { get }
    /// `nil` uses the client's default.
    var timeoutInterval: TimeInterval? { get }
    /// Responses are live state, so by default none comes from a cache.
    var cachePolicy: URLRequest.CachePolicy { get }
    /// The status codes that may come with an empty body.
    var emptyResponseCodes: Set<Int> { get }
    /// `false` never attaches the access token.
    var requiresAuth: Bool { get }
    func asURLRequest(baseURL: URL, encoder: JSONEncoder) throws -> URLRequest
}

public extension JellyfinRequestType {
    var queryItems: [URLQueryItem] {
        []
    }

    var body: JellyfinRequestBody {
        .none
    }

    var headers: HTTPHeaders {
        [:]
    }

    var timeoutInterval: TimeInterval? {
        nil
    }

    var cachePolicy: URLRequest.CachePolicy {
        .reloadIgnoringLocalCacheData
    }

    var emptyResponseCodes: Set<Int> {
        [200, 204, 205]
    }

    var requiresAuth: Bool {
        true
    }

    /// - Throws: `JellyfinRequestError`, or `JellyfinAPIError.invalidServerURL` for an unusable `baseURL`.
    func asURLRequest(baseURL: URL, encoder: JSONEncoder = JellyfinJSON.encoder) throws -> URLRequest {
        var request = try URLRequest(url: resolvedURL(baseURL: baseURL), cachePolicy: cachePolicy)
        request.httpMethod = method.rawValue
        if let timeoutInterval { request.timeoutInterval = timeoutInterval }
        for header in headers {
            request.setValue(header.value, forHTTPHeaderField: header.name)
        }
        request.httpBody = try bodyData(encoder: encoder)
        if request.httpBody == nil {
            request.setValue(nil, forHTTPHeaderField: "Content-Type")
        } else if request.value(forHTTPHeaderField: "Content-Type") == nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func bodyData(encoder: JSONEncoder) throws -> Data? {
        switch body {
            case .none:
                return nil
            case let .rawJSON(data):
                return data
            case let .encodable(value):
                // The encoder's own error can describe the payload, which may be a password.
                guard let data = try? encoder.encode(value) else { throw JellyfinRequestError.invalidBody }
                return data
        }
    }

    private func resolvedURL(baseURL: URL) throws -> URL {
        guard let scope = ServerScope(url: baseURL),
              var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        else { throw JellyfinAPIError.invalidServerURL }
        components.user = nil
        components.password = nil
        components.fragment = nil
        components.percentEncodedPath = try scope.basePath + JellyfinPath.validated(path)
        components.queryItems = queryItems.isEmpty ? nil : queryItems.sorted { $0.name < $1.name }
        // `URLComponents` leaves "+" alone, but the server reads it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url, scope.contains(url) else { throw JellyfinAPIError.invalidServerURL }
        return url
    }
}
