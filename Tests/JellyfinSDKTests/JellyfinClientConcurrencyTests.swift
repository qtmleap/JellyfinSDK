import Foundation
@testable import JellyfinSDK
import JellyfinSDKTesting
import os
import Testing

private final class Log<Value: Sendable>: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: [Value]())
    var values: [Value] {
        storage.withLock { $0 }
    }

    func append(_ value: Value) {
        storage.withLock { $0.append(value) }
    }
}

/// Answers 401 when the gate opens, and reports it from two threads at once, as nothing forbids a transport to do.
private struct RefusingTransport: JellyfinTransport {
    let gate = RequestGate()
    let sent = Log<String?>()

    func data(
        for request: URLRequest, authorizer: JellyfinAuthInterceptor, scope _: ServerScope,
    ) async throws -> (Data, HTTPURLResponse) {
        let (request, id) = (authorizer.authorized(request), UUID())
        sent.append(request.value(forHTTPHeaderField: "Authorization"))
        await gate.pass()
        await withTaskGroup { group in
            for _ in 0 ..< 2 {
                group.addTask { authorizer.didReceive(statusCode: 401, for: request, requestID: id) }
            }
        }
        let response = HTTPURLResponse(url: url("https://a.example"), statusCode: 401, httpVersion: nil, headerFields: nil)
        return try (Data(), #require(response))
    }
}

/// Sends `count` requests at once and counts those that failed with `.unauthorized`.
private func storm(_ client: JellyfinClient, count: Int = 10) async -> Int {
    await withTaskGroup(of: Bool.self) { group in
        for index in 0 ..< count {
            group.addTask {
                do {
                    _ = try await client.item(id: "\(index)")
                    return false
                } catch {
                    return error as? JellyfinAPIError == .unauthorized
                }
            }
        }
        return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
    }
}

@Suite(.timeLimit(.minutes(1)))
struct JellyfinUnauthorizedStormTests {
    private let transport = RefusingTransport()
    private let reports = Log<JellyfinUnauthorizedContext>()
    private let client: JellyfinClient
    private let first = JellyfinUnauthorizedContext(serverURL: url("https://a.example"), userId: "u", epoch: 0)
    private let second = JellyfinUnauthorizedContext(serverURL: url("https://b.example"), userId: "other", epoch: 1)

    init() {
        client = JellyfinClient(
            metadata: TestMetadata(), serverURL: url("https://a.example"), userId: "u", accessToken: "tok", transport: transport,
        )
        client.setOnUnauthorized { [reports] in reports.append($0) }
    }

    @Test func everyRequestReportsOnce() async {
        async let refused = storm(client)
        await transport.gate.waitUntilHolding(10)
        #expect(reports.values.isEmpty)
        await transport.gate.open()
        #expect(await refused == 10)
        #expect(reports.values == Array(repeating: first, count: 10))
    }

    @Test func refusalsOfTheEarlierLoginAreSilent() async {
        async let refused = storm(client)
        await transport.gate.waitUntilHolding(10)
        client.activate(account("other", server: "https://b.example"), accessToken: "new")
        await transport.gate.open()
        #expect(await refused == 10, "the callers still learn about it")
        #expect(reports.values.isEmpty)
        #expect(await storm(client) == 10)
        #expect(reports.values == Array(repeating: second, count: 10))
    }

    /// Requests of both logins are answered in one go.
    @Test func onlyTheCurrentLoginReports() async {
        async let old = storm(client)
        await transport.gate.waitUntilHolding(10)
        client.activate(account("other", server: "https://b.example"), accessToken: "new")
        async let new = storm(client)
        await transport.gate.waitUntilHolding(20)
        await transport.gate.open()
        #expect(await [old, new] == [10, 10])
        #expect(reports.values == Array(repeating: second, count: 10))
        #expect(transport.sent.values.count { $0?.contains(#"Token="tok""#) == true } == 10)
        #expect(transport.sent.values.count { $0?.contains(#"Token="new""#) == true } == 10)
    }

    /// The token alone would not tell these logins apart.
    @Test func signingInAgainWithTheSameTokenIsAnotherLogin() async {
        async let refused = storm(client)
        await transport.gate.waitUntilHolding(10)
        client.activate(account("u"), accessToken: "tok")
        await transport.gate.open()
        #expect(await refused == 10)
        #expect(reports.values.isEmpty)
    }

    /// What apps do in the handler. Must neither deadlock nor touch the login that follows.
    @Test func handlerMaySwitchTheAccount() async {
        client.setOnUnauthorized { [client, reports] context in
            reports.append(context)
            guard context.epoch == 0, client.sessionEpoch == 0 else { return }
            client.activate(account("other", server: "https://b.example"), accessToken: "new")
        }
        async let refused = storm(client)
        await transport.gate.waitUntilHolding(10)
        await transport.gate.open()
        #expect(await refused == 10)
        #expect((1 ... 10).contains(reports.values.count))
        #expect(reports.values.allSatisfy { $0 == first })
        #expect(client.accessToken == "new")
    }
}

/// Runs against Alamofire and a real `URLSession`, with only the socket replaced.
private struct Wire {
    let client: JellyfinClient
    let sent = Log<URLRequest>()
    let reports = Log<JellyfinUnauthorizedContext>()

    init(server: String = "https://a.example/jf", handler: @escaping StubURLProtocol.Handler) {
        let configuration = AlamofireJellyfinTransport.defaultConfiguration()
        StubURLProtocol.install(in: configuration) { [sent] in
            sent.append($0)
            return try handler($0)
        }
        client = JellyfinClient(
            metadata: TestMetadata(), serverURL: url(server), userId: "u", accessToken: "tok",
            transport: AlamofireJellyfinTransport(configuration: configuration),
        )
        client.setOnUnauthorized { [reports] in reports.append($0) }
    }

    var urls: [String?] {
        sent.values.map { $0.url?.absoluteString }
    }

    var authorizations: [String?] {
        sent.values.map { $0.value(forHTTPHeaderField: "Authorization") }
    }
}

private func redirect(to location: String, status: Int = 302) -> StubResponse {
    StubResponse(statusCode: status, headers: ["Location": location])
}

@Suite(.timeLimit(.minutes(1)))
struct JellyfinRedirectMatrixTests {
    @Test func stormThroughURLSessionReportsEveryRequestOnce() async {
        let wire = Wire { _ in .status(401) }
        #expect(await storm(wire.client) == 10)
        #expect(wire.reports.values.count == 10)
        #expect(wire.sent.values.count == 10, "a refused request is not repeated")
    }

    @Test func everyHopInsideTheServerIsAuthorized() async throws {
        let wire = Wire {
            switch $0.url?.lastPathComponent {
                case "1": redirect(to: "https://a.example/jf/Items/2", status: 301)
                case "2": redirect(to: "/jf/Items/3", status: 307)
                case "3": redirect(to: "https://A.example:443/jf/Items/4?x=1", status: 308)
                default: .json(#"{"Id":"4"}"#)
            }
        }
        #expect(try await wire.client.item(id: "1").id == "4")
        #expect(wire.sent.values.map { $0.url?.lastPathComponent } == ["1", "2", "3", "4"])
        #expect(wire.authorizations == Array(repeating: wire.client.authorizationHeaderValue, count: 4))
        #expect(wire.client.authorizationHeaderValue.contains(#"Token="tok""#))
    }

    private static let outside = [
        "https://evil.example/jf/Items/9", "https://a.example.evil.example/jf/Items/9", "https://sub.a.example/jf/Items/9",
        "https://a.example:8443/jf/Items/9", "https://a.example:80/jf/Items/9", "http://a.example/jf/Items/9",
        "http://a.example:443/jf/Items/9", "https://a.example/Items/9", "https://a.example/jfx/Items/9", "/Items/9",
        "https://a.example/jf/../Items/9", "https://a.example/jf/%2e%2e/Items/9", "https://a.example@evil.example/jf/Items/9",
        "https://u:p@a.example/jf/Items/9", "//evil.example/jf/Items/9",
    ]

    @Test(arguments: outside, [301, 302, 303, 307, 308])
    func redirectOutOfTheServerIsRefused(location: String, status: Int) async {
        let wire = Wire { _ in redirect(to: location, status: status) }
        await #expect(throws: JellyfinAPIError.httpError(statusCode: status)) { try await wire.client.item(id: "1") }
        #expect(wire.urls == ["https://a.example/jf/Items/1"])
    }

    /// A trusted hop must not make the next one trusted.
    @Test(arguments: outside)
    func laterHopOutOfTheServerIsRefused(location: String) async {
        let wire = Wire { redirect(to: $0.url?.lastPathComponent == "1" ? "/jf/Items/2" : location) }
        await #expect(throws: JellyfinAPIError.httpError(statusCode: 302)) { try await wire.client.item(id: "1") }
        #expect(wire.urls == ["https://a.example/jf/Items/1", "https://a.example/jf/Items/2"])
    }
}

@Suite(.timeLimit(.minutes(1)))
struct JellyfinRetryAfterMatrixTests {
    /// How long the client says to wait, through a real `URLSession`.
    private func retryAfter(status: Int, header: String, name: String = "Retry-After") async throws -> TimeInterval? {
        let wire = Wire { _ in StubResponse(statusCode: status, headers: [name: header]) }
        let error = await #expect(throws: JellyfinAPIError.self) { try await wire.client.item(id: "1") }
        #expect(wire.sent.values.count == 1)
        switch (status, error) {
            case let (429, .rateLimited(seconds)), let (503, .serviceUnavailable(seconds)): return seconds
            default:
                Issue.record("Status \(status) became \(String(describing: error))")
                return nil
        }
    }

    @Test(arguments: [429, 503], [
        ("0", 0), ("12", 12), ("86400", 86400), ("-1", nil), ("-0.5", nil), ("soon", nil), ("12s", nil), ("12, 13", nil),
        ("Sun, 06 Nov 1994 08:49:37 GMT", 0), ("Sun, 06 Foo 2094 08:49:37 GMT", nil), ("Sun, 32 Nov 2094 08:49:37 GMT", nil),
        ("Sun, 06 Nov 2094 25:49:37 GMT", nil), ("Sun, 06 Nov 2094", nil), ("2094-11-06T08:49:37Z", nil),
    ] as [(String, TimeInterval?)])
    func headerValues(status: Int, value: (header: String, expected: TimeInterval?)) async throws {
        #expect(try await retryAfter(status: status, header: value.header) == value.expected)
    }

    @Test(arguments: [429, 503])
    func futureDateIsATimeFromNow(status: Int) async throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        let header = formatter.string(from: Date(timeIntervalSinceNow: 3600))
        let seconds = try #require(try await retryAfter(status: status, header: header, name: "retry-after"))
        // The header has no fractions, and the request may take a while on a busy machine.
        #expect(seconds > 3600 - 60 && seconds <= 3600)
    }

    @Test(arguments: [429, 503])
    func dateIsComparedWithNow(status: Int) throws {
        let headers = ["Retry-After": "Wed, 01 Jan 2025 00:00:30 GMT"]
        let response = try #require(HTTPURLResponse(
            url: url("https://a.example"), statusCode: status, httpVersion: nil, headerFields: headers,
        ))
        for (now, expected) in [(1_735_689_600.0, 30.0), (1_735_689_629.5, 0.5), (1_735_689_630, 0), (1_735_689_700, 0)] {
            let error = JellyfinAPIError(response: response, now: Date(timeIntervalSince1970: now))
            #expect(error == (status == 429 ? .rateLimited(retryAfter: expected) : .serviceUnavailable(retryAfter: expected)))
        }
    }
}

@Suite(.timeLimit(.minutes(1)))
struct JellyfinSessionReportWireTests {
    private static let reports: [@Sendable (JellyfinClient) async throws -> Void] = [
        { try await $0.reportPlaybackStart(.init(itemId: "曲", positionTicks: 0, playMethod: .directStream)) },
        { try await $0.reportPlaybackProgress(.init(itemId: "i", positionTicks: -5, playMethod: .directPlay, isPaused: true)) },
        { try await $0.reportPlaybackPing(playSessionId: "a+b&c") },
        { try await $0.reportPlaybackStopped(.init(itemId: "i", positionTicks: nil)) },
        { try await $0.reportCapabilities(.init(playableMediaTypes: [])) },
    ]

    /// `URLSession` hands the body to a protocol as a stream.
    private func body(_ request: URLRequest) throws -> NSDictionary? {
        guard let stream = request.httpBodyStream else {
            return try request.httpBody.map { try #require(JSONSerialization.jsonObject(with: $0) as? NSDictionary) }
        }
        stream.open()
        defer { stream.close() }
        return try #require(JSONSerialization.jsonObject(with: stream) as? NSDictionary)
    }

    @Test func reportsAsTheyLeaveTheDevice() async throws {
        let wire = Wire { _ in .status(204) }
        for report in Self.reports {
            try await report(wire.client)
        }
        #expect(wire.urls == [
            "https://a.example/jf/Sessions/Playing", "https://a.example/jf/Sessions/Playing/Progress",
            "https://a.example/jf/Sessions/Playing/Ping?playSessionId=a%2Bb%26c",
            "https://a.example/jf/Sessions/Playing/Stopped", "https://a.example/jf/Sessions/Capabilities/Full",
        ])
        #expect(wire.sent.values.map(\.httpMethod) == Array(repeating: "POST", count: 5))
        #expect(wire.authorizations == Array(repeating: wire.client.authorizationHeaderValue, count: 5))
        let json = "application/json"
        #expect(wire.sent.values.map { $0.value(forHTTPHeaderField: "Content-Type") } == [json, json, nil, json, json])
        #expect(try wire.sent.values.map(body) == [
            [
                "ItemId": "曲", "PositionTicks": 0, "PlayMethod": "DirectStream", "IsPaused": false, "IsMuted": false,
                "CanSeek": true, "RepeatMode": "RepeatNone", "PlaybackOrder": "Default",
            ],
            [
                "ItemId": "i", "PositionTicks": 0, "PlayMethod": "DirectPlay", "IsPaused": true, "IsMuted": false,
                "CanSeek": true, "RepeatMode": "RepeatNone", "PlaybackOrder": "Default",
            ],
            nil,
            // A missing position means "played to the end", which 0 or null would not.
            ["ItemId": "i", "Failed": false],
            [
                "PlayableMediaTypes": [String](), "SupportedCommands": [String](), "SupportsMediaControl": false,
                "SupportsPersistentIdentifier": true,
            ],
        ] as [NSDictionary?])
    }

    @Test(arguments: [
        (400, JellyfinAPIError.httpError(statusCode: 400)), (401, .unauthorized), (403, .forbidden), (404, .notFound),
        (500, .httpError(statusCode: 500)), (503, .serviceUnavailable(retryAfter: nil)),
    ])
    func failuresReachTheCallerOnce(status: Int, expected: JellyfinAPIError) async {
        for report in Self.reports {
            let wire = Wire { _ in StubResponse(statusCode: status, body: Data("<html>".utf8)) }
            await #expect(throws: expected) { try await report(wire.client) }
            #expect(wire.sent.values.count == 1)
            #expect(wire.reports.values.count == (status == 401 ? 1 : 0))
        }
    }

    @Test func lostConnectionReachesTheCaller() async {
        for report in Self.reports {
            let wire = Wire { _ in throw URLError(.timedOut) }
            await #expect(throws: JellyfinAPIError.timeout) { try await report(wire.client) }
            #expect(wire.reports.values.isEmpty)
        }
    }
}
