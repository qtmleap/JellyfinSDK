import Foundation
import JellyfinSDK
import os

/// An HTTP answer without a server.
public struct StubResponse: Sendable {
    public var statusCode: Int
    public var headers: [String: String]
    public var body: Data

    public init(statusCode: Int = 200, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    public static func json(_ text: String, statusCode: Int = 200) -> StubResponse {
        StubResponse(statusCode: statusCode, headers: ["Content-Type": "application/json"], body: Data(text.utf8))
    }

    public static func status(_ statusCode: Int) -> StubResponse {
        StubResponse(statusCode: statusCode)
    }

    func httpResponse(for request: URLRequest) throws -> HTTPURLResponse {
        guard let url = request.url, let response = HTTPURLResponse(
            url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: headers,
        ) else { throw URLError(.badURL) }
        return response
    }
}

/// Answers requests from a closure, without URLSession, and records them as they would have been sent.
public final class StubJellyfinTransport: JellyfinTransport {
    public typealias Handler = @Sendable (URLRequest) async throws -> StubResponse

    private struct State {
        var requests: [URLRequest] = []
        var clearCacheCount = 0
    }

    private let handler: Handler
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// - Parameter handler: Throw a `URLError` to simulate a connection that fails.
    public init(handler: @escaping Handler) {
        self.handler = handler
    }

    /// The requests so far, authentication headers included.
    public var requests: [URLRequest] {
        state.withLock { $0.requests }
    }

    public var clearCacheCount: Int {
        state.withLock { $0.clearCacheCount }
    }

    public func data(
        for request: URLRequest,
        authorizer: JellyfinAuthInterceptor,
        scope _: ServerScope,
    ) async throws -> (Data, HTTPURLResponse) {
        let sent = authorizer.authorized(request)
        state.withLock { $0.requests.append(sent) }
        let stub = try await handler(sent)
        let response = try stub.httpResponse(for: sent)
        authorizer.didReceive(statusCode: stub.statusCode, for: sent, requestID: UUID())
        return (stub.body, response)
    }

    public func clearCache() {
        state.withLock { $0.clearCacheCount += 1 }
    }
}
