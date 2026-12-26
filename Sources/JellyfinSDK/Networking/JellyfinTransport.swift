import Alamofire
import Foundation

/// Sends requests for `JellyfinClient` and `JellyfinAuthService`. Replaceable to test without a network.
public protocol JellyfinTransport: Sendable {
    /// Sends `request` after passing it through `authorizer.authorized(_:)`, and reports the answer with
    /// `authorizer.didReceive(statusCode:for:requestID:)`.
    ///
    /// Returns every HTTP response, whatever its status. Must not follow a redirect that leaves `scope`, because the
    /// request carries the access token.
    func data(
        for request: URLRequest,
        authorizer: JellyfinAuthInterceptor,
        scope: ServerScope,
    ) async throws -> (Data, HTTPURLResponse)

    /// Drops all cached responses.
    func clearCache()
}

public extension JellyfinTransport {
    func clearCache() {}
}

public final class AlamofireJellyfinTransport: JellyfinTransport {
    private let session: Session

    /// - Parameter configuration: Its cache is the only one used; see `defaultConfiguration()`.
    public init(configuration: URLSessionConfiguration = defaultConfiguration()) {
        session = Session(configuration: configuration)
    }

    /// For the signed-in client. Fails without waiting for a connection, so that the app can offer to try again.
    ///
    /// The cache has no disk part: responses hold one account's library and would outlive its sign-out.
    public static func defaultConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.af.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.waitsForConnectivity = false
        configuration.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 0)
        return configuration
    }

    /// For requests outside of the current session, such as discovery, sign-in and sign-out: 8 seconds, and no cookies,
    /// cache or stored credentials.
    public static func isolatedConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 8
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        return configuration
    }

    public func data(
        for request: URLRequest,
        authorizer: JellyfinAuthInterceptor,
        scope: ServerScope,
    ) async throws -> (Data, HTTPURLResponse) {
        let redirector = Redirector(behavior: .modify { _, redirected, _ in
            // `URLSession` drops the `Authorization` header when it follows a redirect.
            scope.contains(redirected.url) ? authorizer.authorized(redirected) : nil
        })
        // The cache does not tell accounts apart, so an answer that arrives after a sign-out must not be stored.
        let cacher = ResponseCacher(behavior: .modify { _, response in
            authorizer.isCurrent ? response : nil
        })
        let response = await session.request(request, interceptor: authorizer)
            .redirect(using: redirector)
            .cacheResponse(using: cacher)
            .validate(statusCode: 200 ..< 300)
            // Empty bodies are judged by the caller.
            .serializingData(automaticallyCancelling: true, emptyResponseCodes: Set(200 ..< 300))
            .response
        if Task.isCancelled || response.error?.isExplicitlyCancelledError == true { throw CancellationError() }

        switch response.result {
            case let .success(data):
                guard let http = response.response else { throw URLError(.badServerResponse) }
                return (data, http)
            case let .failure(error):
                // The status comes first: an empty 5xx also fails serialization, which says nothing about the cause.
                if let http = response.response, !(200 ..< 300).contains(http.statusCode) {
                    return (response.data ?? Data(), http)
                }
                throw error.underlyingError ?? error
        }
    }

    public func clearCache() {
        session.sessionConfiguration.urlCache?.removeAllCachedResponses()
    }
}
