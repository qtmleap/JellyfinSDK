import Foundation
import os

/// Answers the requests of a real `URLSession`, to test everything above the socket, redirects included.
///
/// Every configuration has its own handler, so tests can run in parallel.
public final class StubURLProtocol: URLProtocol {
    public typealias Handler = @Sendable (URLRequest) throws -> StubResponse

    private static let handlerHeader = "X-Stub-Handler"
    private static let handlers = OSAllocatedUnfairLock(initialState: [String: Handler]())

    /// Adds the stub to `configuration`. An answer with status 3xx and a `Location` header is a redirect.
    public static func install(in configuration: URLSessionConfiguration, handler: @escaping Handler) {
        let id = UUID().uuidString
        handlers.withLock { $0[id] = handler }
        configuration.protocolClasses = [StubURLProtocol.self]
        configuration.httpAdditionalHeaders = (configuration.httpAdditionalHeaders ?? [:])
            .merging([handlerHeader: id]) { _, new in new }
    }

    override public static func canInit(with request: URLRequest) -> Bool {
        request.value(forHTTPHeaderField: handlerHeader) != nil
    }

    override public static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override public func startLoading() {
        let id = request.value(forHTTPHeaderField: Self.handlerHeader) ?? ""
        do {
            guard let handler = Self.handlers.withLock({ $0[id] }) else { throw URLError(.unsupportedURL) }
            let stub = try handler(request)
            let response = try stub.httpResponse(for: request)
            if (300 ..< 400).contains(stub.statusCode), let location = stub.headers["Location"] {
                var redirected = request
                // As the real protocol does, also within one host.
                redirected.setValue(nil, forHTTPHeaderField: "Authorization")
                redirected.url = URL(string: location, relativeTo: request.url)?.absoluteURL
                client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
            client?.urlProtocol(self, didLoad: stub.body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override public func stopLoading() {}
}
