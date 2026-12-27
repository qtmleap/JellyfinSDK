import Alamofire
import Foundation
@testable import JellyfinSDK
import JellyfinSDKTesting
import os
import Testing

private struct Item: Decodable, Equatable {
    let name: String
}

private struct GetItem: JellyfinRequestType {
    typealias ResponseType = Item
    var path = "/Items/1"
    var method = HTTPMethod.get
    var emptyResponseCodes: Set<Int> = [204]
    var requiresAuth = true
    var cachePolicy = URLRequest.CachePolicy.reloadIgnoringLocalCacheData
}

private struct PostNothing: JellyfinRequestType {
    let path = "/Sessions/Playing"
    let method = HTTPMethod.post
}

private struct GetRaw: JellyfinRequestType {
    typealias ResponseType = Data
    let path = "/Raw"
    let method = HTTPMethod.get
}

private struct GetOptional: JellyfinRequestType {
    typealias ResponseType = Item?
    let path = "/Maybe"
    let method = HTTPMethod.get
}

/// Replaces the default `asURLRequest`, and with it the default checks.
private struct Escaping: JellyfinRequestType {
    let target: String
    let path = "/Items/1"
    let method = HTTPMethod.get
    func asURLRequest(baseURL _: URL, encoder _: JSONEncoder) throws -> URLRequest {
        URLRequest(url: url(target))
    }
}

/// Reports every 401 twice, as Alamofire does after validation and again after serialization.
private struct RepeatingTransport: JellyfinTransport {
    let requestID: @Sendable () -> UUID
    func data(
        for request: URLRequest, authorizer: JellyfinAuthInterceptor, scope _: ServerScope,
    ) async throws -> (Data, HTTPURLResponse) {
        let (sent, id) = (authorizer.authorized(request), requestID())
        for _ in 0 ..< 2 {
            authorizer.didReceive(statusCode: 401, for: sent, requestID: id)
        }
        let response = HTTPURLResponse(url: url("https://a.example/jf"), statusCode: 401, httpVersion: nil, headerFields: nil)
        return try (Data(), #require(response))
    }
}

private final class Recorder<Value: Sendable>: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: [Value]())
    var values: [Value] {
        storage.withLock { $0 }
    }

    func append(_ value: Value) {
        storage.withLock { $0.append(value) }
    }
}

/// Runs against Alamofire and a real `URLSession`, with only the socket replaced.
struct JellyfinClientTests {
    private let server = url("https://a.example/jf")

    private func client(
        token: String? = "tok",
        handler: @escaping StubURLProtocol.Handler,
    ) -> (JellyfinClient, Recorder<JellyfinUnauthorizedContext>) {
        let configuration = AlamofireJellyfinTransport.defaultConfiguration()
        StubURLProtocol.install(in: configuration, handler: handler)
        let client = JellyfinClient(
            metadata: TestMetadata(), serverURL: server, userId: "u", accessToken: token,
            transport: AlamofireJellyfinTransport(configuration: configuration),
        )
        let recorder = Recorder<JellyfinUnauthorizedContext>()
        client.setOnUnauthorized { recorder.append($0) }
        return (client, recorder)
    }

    // MARK: - Responses

    @Test func requestCarriesTheLogin() async throws {
        let sent = Recorder<URLRequest>()
        let (client, _) = client { sent.append($0); return .json(#"{"name":"x"}"#) }
        #expect(try await client.send(GetItem()) == Item(name: "x"))
        let request = try #require(sent.values.first)
        #expect(request.url?.absoluteString == "https://a.example/jf/Items/1")
        #expect(request.value(forHTTPHeaderField: "Authorization") == client.authorizationHeaderValue)
        #expect(request.value(forHTTPHeaderField: "Authorization")?.contains(#"Token="tok""#) == true)
        #expect(request.value(forHTTPHeaderField: "X-Emby-Token") == nil)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "TestClient/1.2.3")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == nil)
    }

    @Test func anonymousRequestCarriesNoToken() async throws {
        let sent = Recorder<URLRequest>()
        let (client, unauthorized) = client { sent.append($0); return .status(401) }
        await #expect(throws: JellyfinAPIError.unauthorized) { try await client.send(GetItem(requiresAuth: false)) }
        let request = try #require(sent.values.first)
        #expect(request.value(forHTTPHeaderField: "X-Emby-Token") == nil)
        #expect(request.value(forHTTPHeaderField: "Authorization")?.contains("Token=") == false)
        #expect(unauthorized.values.isEmpty)
    }

    /// An empty body also fails serialization; the status must win.
    @Test(arguments: [
        (400, JellyfinAPIError.httpError(statusCode: 400)), (401, .unauthorized), (403, .forbidden), (404, .notFound),
        (429, .rateLimited(retryAfter: nil)), (500, .httpError(statusCode: 500)), (503, .serviceUnavailable(retryAfter: nil)),
        (410, .endpointObsolete),
    ])
    func statusDecidesTheError(status: Int, expected: JellyfinAPIError) async {
        for body in ["", "<html>secret</html>"] {
            let (client, _) = client { _ in StubResponse(statusCode: status, body: Data(body.utf8)) }
            await #expect(throws: expected) { try await client.send(GetItem()) }
            await #expect(throws: expected) { try await client.send(PostNothing()) }
        }
    }

    @Test func retryAfterIsRead() async {
        let (client, _) = client { _ in StubResponse(statusCode: 429, headers: ["Retry-After": "12"]) }
        await #expect(throws: JellyfinAPIError.rateLimited(retryAfter: 12)) { try await client.send(GetItem()) }
    }

    @Test func emptyAndRawResponses() async throws {
        let (empty, _) = client { _ in .status(200) }
        #expect(try await empty.send(PostNothing()) == JellyfinEmptyResponse())
        #expect(try await empty.send(GetRaw()) == Data())
        #expect(try await empty.send(GetOptional()) == nil)
        await #expect(throws: JellyfinAPIError.decodingError(kind: "empty response")) { try await empty.send(GetItem()) }

        let (text, _) = client { _ in .json("not json") }
        #expect(try await text.send(PostNothing()) == JellyfinEmptyResponse())
        #expect(try await text.send(GetRaw()) == Data("not json".utf8))
        await #expect(throws: JellyfinAPIError.decodingError(kind: "decoding.dataCorrupted")) { try await text.send(GetItem()) }
    }

    @Test(arguments: [
        (URLError.Code.notConnectedToInternet, JellyfinAPIError.networkUnavailable), (.timedOut, .timeout),
        (.serverCertificateUntrusted, .untrustedCertificate), (.secureConnectionFailed, .sslError),
        (.appTransportSecurityRequiresSecureConnection, .insecureConnectionBlocked),
        (.cannotConnectToHost, .transportError(code: "NSURLErrorDomain#-1004")),
    ])
    func connectionFailures(code: URLError.Code, expected: JellyfinAPIError) async {
        let (client, _) = client { _ in throw URLError(code) }
        await #expect(throws: expected) { try await client.send(GetItem()) }
    }

    @Test func transientErrors() {
        for error: JellyfinAPIError in [
            .timeout, .networkUnavailable, .transportError(code: ""), .rateLimited(retryAfter: 1), .httpError(statusCode: 502),
            .serviceUnavailable(retryAfter: nil), .serviceUnavailable(retryAfter: 5),
        ] {
            #expect(error.isTransient)
        }
        for error: JellyfinAPIError in [
            .unauthorized, .notFound, .sslError, .cancelled, .httpError(statusCode: 400), .endpointObsolete,
            .untrustedCertificate, .insecureConnectionBlocked, .localNetworkDenied,
        ] {
            #expect(!error.isTransient)
        }
    }

    // MARK: - Cancellation

    @Test func cancellationIsNotAnError() async {
        let started = AsyncStream<Void>.makeStream()
        let stub = StubJellyfinTransport { _ in
            started.continuation.yield()
            try await Task.sleep(for: .seconds(60))
            return .status(200)
        }
        let client = JellyfinClient(metadata: TestMetadata(), serverURL: server, transport: stub)
        let task = Task { try await client.send(GetItem()) }
        for await _ in started.stream {
            break
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func cancelledSessionTaskIsACancellation() async {
        let (client, _) = client { _ in throw URLError(.cancelled) }
        await #expect(throws: CancellationError.self) { try await client.send(GetItem()) }
    }

    // MARK: - Unauthorized

    @Test func refusedTokenIsReportedOncePerRequest() async {
        let (client, unauthorized) = client { _ in .status(401) }
        await #expect(throws: JellyfinAPIError.unauthorized) { try await client.send(GetItem()) }
        #expect(unauthorized.values == [JellyfinUnauthorizedContext(serverURL: server, userId: "u", epoch: 0)])
        _ = try? await client.send(PostNothing())
        #expect(unauthorized.values.count == 2)
    }

    @Test func repeatedReportOfTheSameRequestCountsOnce() async {
        let id = OSAllocatedUnfairLock(initialState: UUID())
        let client = JellyfinClient(
            metadata: TestMetadata(), serverURL: server, userId: "u", accessToken: "tok",
            transport: RepeatingTransport { id.withLock { $0 } },
        )
        let unauthorized = Recorder<JellyfinUnauthorizedContext>()
        client.setOnUnauthorized { unauthorized.append($0) }
        await #expect(throws: JellyfinAPIError.unauthorized) { try await client.send(GetItem()) }
        #expect(unauthorized.values == [JellyfinUnauthorizedContext(serverURL: server, userId: "u", epoch: 0)])
        // The same ID once more, then another one.
        _ = try? await client.send(GetItem())
        #expect(unauthorized.values.count == 1)
        id.withLock { $0 = UUID() }
        _ = try? await client.send(GetItem())
        #expect(unauthorized.values.count == 2)
    }

    @Test func otherStatusesDoNotReport() async {
        let (client, unauthorized) = client { _ in .status(403) }
        _ = try? await client.send(GetItem())
        #expect(unauthorized.values.isEmpty)
    }

    /// The account is switched while the request is on its way.
    @Test func lateRefusalOfAnEarlierLoginIsIgnored() async {
        let holder = OSAllocatedUnfairLock<JellyfinClient?>(initialState: nil)
        let (client, unauthorized) = client { _ in
            holder.withLock { $0 }?.activate(account("other"), accessToken: "tok")
            return .status(401)
        }
        holder.withLock { $0 = client }
        await #expect(throws: JellyfinAPIError.unauthorized) { try await client.send(GetItem()) }
        #expect(client.sessionEpoch == 1)
        #expect(unauthorized.values.isEmpty)
    }

    @Test func otherLoadersReportThroughTheSameCheck() {
        let (client, unauthorized) = client { _ in .status(200) }
        client.noteUnauthorized(forToken: "old", epoch: 0)
        client.noteUnauthorized(forToken: "tok", epoch: 7)
        #expect(unauthorized.values.isEmpty)
        client.noteUnauthorized(forToken: "tok", epoch: 0)
        #expect(unauthorized.values.count == 1)
    }

    @Test func recentIDsForgetTheOldest() {
        var recent = RecentIDs(capacity: 2)
        let ids = [UUID(), UUID(), UUID()]
        var results = ids.map { recent.insert($0) }
        results += [recent.insert(ids[2]), recent.insert(ids[0])]
        #expect(results == [true, true, true, false, true])
        #expect(recent.ids.count == 2)
    }

    // MARK: - Scope

    @Test(arguments: [
        "https://evil.example/jf/Items/1", "https://a.example/other", "https://a.example/jfx", "http://a.example/jf/Items/1",
        "https://a.example:444/jf/Items/1", "https://a.example/jf/../Items", "https://u:p@a.example/jf/Items/1",
    ])
    func customRequestCannotLeaveTheServer(target: String) async throws {
        let stub = StubJellyfinTransport { _ in .status(200) }
        let client = JellyfinClient(metadata: TestMetadata(), serverURL: server, accessToken: "tok", transport: stub)
        await #expect(throws: JellyfinAPIError.invalidServerURL) { try await client.send(Escaping(target: target)) }
        #expect(stub.requests.isEmpty)
        _ = try await client.send(Escaping(target: "https://a.example/jf/Custom"))
        #expect(stub.requests.count == 1)
    }

    // MARK: - Redirects and Cache

    @Test func redirectInsideTheServerIsFollowed() async throws {
        let sent = Recorder<String?>()
        let (client, _) = client { request in
            sent.append(request.value(forHTTPHeaderField: "Authorization"))
            return request.url?.lastPathComponent == "1"
                ? StubResponse(statusCode: 302, headers: ["Location": "https://a.example/jf/Items/2"])
                : .json(#"{"name":"moved"}"#)
        }
        #expect(try await client.send(GetItem()).name == "moved")
        #expect(sent.values == [client.authorizationHeaderValue, client.authorizationHeaderValue])
    }

    @Test(arguments: ["https://evil.example/jf/Items/1", "http://a.example/jf/Items/1", "https://a.example/other"])
    func redirectOutOfTheServerIsRefused(location: String) async {
        let sent = Recorder<URL?>()
        let (client, _) = client {
            sent.append($0.url)
            return StubResponse(statusCode: 302, headers: ["Location": location])
        }
        await #expect(throws: JellyfinAPIError.httpError(statusCode: 302)) { try await client.send(GetItem()) }
        #expect(sent.values.map { $0?.absoluteString } == ["https://a.example/jf/Items/1"])
    }

    @Test func sessionChangeClearsTheCacheAndNotifiesSynchronously() {
        let stub = StubJellyfinTransport { _ in .status(200) }
        let client = JellyfinClient(metadata: TestMetadata(), serverURL: server, transport: stub)
        let changes = Recorder<JellyfinSessionSnapshot?>()
        client.setOnSessionChange { changes.append($0) }

        client.activate(AuthenticatedSession(account: account("u", server: "https://b.example"), accessToken: "t"))
        #expect(changes.values.last == client.session)
        #expect(client.session == JellyfinSessionSnapshot(
            serverURL: url("https://b.example"), userId: "u", accessToken: "t", epoch: 1,
        ))
        client.deactivate()
        #expect(changes.values.count == 2 && changes.values.last == .some(nil))
        #expect(client.serverURL == url("https://b.example"))
        #expect(client.accessToken == nil && client.userId == nil && client.sessionEpoch == 2)
        #expect(stub.clearCacheCount == 2)
    }

    @Test func delegateIsHeldWeakly() {
        final class Delegate: JellyfinSessionDelegate {
            let changes = Recorder<Int?>()
            func didChangeSession(_ snapshot: JellyfinSessionSnapshot?) {
                changes.append(snapshot?.epoch)
            }
        }
        let client = JellyfinClient(metadata: TestMetadata(), transport: StubJellyfinTransport { _ in .status(200) })
        var delegate: Delegate? = Delegate()
        let changes = delegate?.changes
        client.setDelegate(delegate)
        client.activate(account("u"), accessToken: "t")
        delegate = nil
        client.deactivate()
        #expect(changes?.values == [1])
    }

    @Test func missingServerIsReported() async {
        let client = JellyfinClient(metadata: TestMetadata(), transport: StubJellyfinTransport { _ in .status(200) })
        await #expect(throws: JellyfinAPIError.invalidServerURL) { try await client.send(GetItem()) }
    }

    @Test func configurationsKeepNothingOnDisk() {
        let configuration = AlamofireJellyfinTransport.defaultConfiguration()
        #expect(configuration.urlCache?.diskCapacity == 0)
        #expect(configuration.urlCache?.memoryCapacity == 32 * 1024 * 1024)
        let isolated = AlamofireJellyfinTransport.isolatedConfiguration()
        #expect(isolated.urlCache == nil && isolated.httpCookieStorage == nil && isolated.urlCredentialStorage == nil)
        #expect(isolated.timeoutIntervalForRequest == 8 && isolated.timeoutIntervalForResource == 8)
    }
}
