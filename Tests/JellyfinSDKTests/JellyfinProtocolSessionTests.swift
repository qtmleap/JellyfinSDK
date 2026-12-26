import Foundation
@testable import JellyfinSDK
import JellyfinSDKTesting
import os
import Testing

private func json(_ request: URLRequest) throws -> NSDictionary {
    let body = try #require(request.httpBody)
    return try #require(JSONSerialization.jsonObject(with: body) as? NSDictionary)
}

private func hasToken(_ request: URLRequest) -> Bool {
    request.value(forHTTPHeaderField: "Authorization")?.contains(#"Token="tok""#) == true
}

/// Method and URL without the query.
private func route(_ request: URLRequest) -> String {
    let url = request.url?.absoluteString.prefix { $0 != "?" }
    return "\(request.httpMethod ?? "") \(url ?? "")"
}

private func makeClient(_ handler: @escaping StubJellyfinTransport.Handler) -> (JellyfinClient, StubJellyfinTransport) {
    let transport = StubJellyfinTransport(handler: handler)
    let client = JellyfinClient(
        metadata: TestMetadata(), serverURL: url("https://a.example/jf"), userId: "u", accessToken: "tok", transport: transport,
    )
    return (client, transport)
}

private func makeClient(path: String, _ answer: StubResponse) -> (JellyfinClient, StubJellyfinTransport) {
    makeClient { $0.url?.path == "/jf" + path ? answer : .status(404) }
}

struct JellyfinPlaybackTicksTests {
    @Test(arguments: [
        (0, 0), (1.5, 15_000_000), (0.000_000_14, 1), (0.000_000_16, 2), (-0.0, 0), (-1, 0), (-.infinity, 0), (.nan, 0),
        (.signalingNaN, 0), (.infinity, 0), (.greatestFiniteMagnitude, .max), (922_337_203_685.4775, 9_223_372_036_854_775_000),
        (922_337_203_685.4776, .max), (.leastNonzeroMagnitude, 0),
    ] as [(TimeInterval, Int64)])
    func anyTimeHasTicks(seconds: TimeInterval, ticks: Int64) {
        let result = JellyfinPlaybackTicks.ticks(fromSeconds: seconds)
        // A `Double` near the limit is only exact to 1024 ticks.
        #expect(abs(result - ticks) <= (ticks > 1 << 53 ? 1024 : 0))
    }

    @Test func ticksBecomeSeconds() {
        #expect(JellyfinPlaybackTicks.seconds(fromTicks: 15_000_000) == 1.5)
        #expect(JellyfinPlaybackTicks.seconds(fromTicks: .max).isFinite)
    }

    @Test func payloadsHoldNoNegativePosition() {
        #expect(PlaybackProgressPayload(itemId: "i", positionTicks: .min, playMethod: .directPlay).positionTicks == 0)
        #expect(PlaybackStopPayload(itemId: "i", positionTicks: -1).positionTicks == 0)
        #expect(PlaybackStopPayload(itemId: "i", positionTicks: nil).positionTicks == nil)
    }
}

struct JellyfinProtocolSessionTests {
    @Test func reportsAreSentAsTheServerReadsThem() async throws {
        let (client, transport) = makeClient { _ in .status(204) }
        let progress = PlaybackProgressPayload(
            itemId: "i", positionTicks: 5, playMethod: .transcode, playSessionId: "ps", mediaSourceId: "m", liveStreamId: "l",
            playlistItemId: "pl", audioStreamIndex: 1, subtitleStreamIndex: -1, isPaused: true, isMuted: true, canSeek: false,
            volumeLevel: 70, repeatMode: .all, playbackOrder: .shuffle,
        )
        try await client.reportPlaybackStart(PlaybackStartPayload(itemId: "i", positionTicks: nil, playMethod: .directPlay))
        try await client.reportPlaybackProgress(progress)
        try await client.reportPlaybackStopped(PlaybackStopPayload(
            itemId: "i", positionTicks: 5, playSessionId: "ps", mediaSourceId: "m", liveStreamId: "l", playlistItemId: "pl",
            failed: true,
        ))
        try await client.reportCapabilities(ClientCapabilitiesPayload(
            playableMediaTypes: ["Audio", "Video"], supportedCommands: ["SetVolume"], supportsMediaControl: true,
            appStoreUrl: "https://s", iconUrl: "https://i",
        ))

        let requests = transport.requests
        #expect(requests.map { $0.url?.path } == [
            "/jf/Sessions/Playing", "/jf/Sessions/Playing/Progress", "/jf/Sessions/Playing/Stopped",
            "/jf/Sessions/Capabilities/Full",
        ])
        for request in requests {
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(hasToken(request))
        }
        #expect(try requests.map(json) == [
            [
                "ItemId": "i", "PlayMethod": "DirectPlay", "IsPaused": false, "IsMuted": false, "CanSeek": true,
                "RepeatMode": "RepeatNone", "PlaybackOrder": "Default",
            ],
            [
                "ItemId": "i", "PositionTicks": 5, "PlayMethod": "Transcode", "PlaySessionId": "ps", "MediaSourceId": "m",
                "LiveStreamId": "l", "PlaylistItemId": "pl", "AudioStreamIndex": 1, "SubtitleStreamIndex": -1,
                "IsPaused": true, "IsMuted": true, "CanSeek": false, "VolumeLevel": 70, "RepeatMode": "RepeatAll",
                "PlaybackOrder": "Shuffle",
            ],
            [
                "ItemId": "i", "PositionTicks": 5, "PlaySessionId": "ps", "MediaSourceId": "m", "LiveStreamId": "l",
                "PlaylistItemId": "pl", "Failed": true,
            ],
            [
                "PlayableMediaTypes": ["Audio", "Video"], "SupportedCommands": ["SetVolume"], "SupportsMediaControl": true,
                "SupportsPersistentIdentifier": true, "AppStoreUrl": "https://s", "IconUrl": "https://i",
            ],
        ] as [NSDictionary])
        let body = try #require(requests[1].httpBody)
        #expect(try JellyfinJSON.decoder.decode(PlaybackProgressPayload.self, from: body) == progress)
    }

    @Test func bodylessRequestsHaveNeitherBodyNorContentType() async throws {
        let (client, transport) = makeClient { $0.url?.path.hasPrefix("/jf/QuickConnect") == true ? .json("true") : .status(204) }
        try await client.reportPlaybackPing(playSessionId: "p s")
        try await client.markFavorite(itemId: "i")
        try await client.unmarkFavorite(itemId: "i")
        try await client.markPlayed(itemId: "i")
        try await client.unmarkPlayed(itemId: "i")
        try await client.authorizeQuickConnect(code: "123456")
        #expect(transport.requests.map { "\($0.httpMethod ?? "") \($0.url?.absoluteString.dropFirst(20) ?? "")" } == [
            "POST /Sessions/Playing/Ping?playSessionId=p%20s", "POST /UserFavoriteItems/i", "DELETE /UserFavoriteItems/i",
            "POST /UserPlayedItems/i", "DELETE /UserPlayedItems/i", "GET /QuickConnect/Enabled",
            "POST /QuickConnect/Authorize?code=123456",
        ])
        for request in transport.requests {
            #expect(request.httpBody == nil)
            #expect(request.value(forHTTPHeaderField: "Content-Type") == nil)
        }
    }
}

struct JellyfinProtocolClientTests {
    @Test(arguments: [#""Jellyfin Server""#, "Jellyfin Server", "Jellyfin Server\n"])
    func pingNamesTheServerWithoutTheToken(body: String) async throws {
        let (client, transport) = makeClient(path: "/System/Ping", .json(body))
        #expect(try await client.ping() == "Jellyfin Server")
        #expect(transport.requests.map(hasToken) == [false])
    }

    @Test func systemInfoNeedsTheToken() async throws {
        let (client, transport) = makeClient(path: "/System/Info", .json(#"{"Id":"s","Version":"10.10.7"}"#))
        #expect(try await client.systemInfo().version == "10.10.7")
        #expect(transport.requests.map(hasToken) == [true])
    }

    @Test func systemTimeWorksOnServersWithAndWithoutTheNewRoute() async throws {
        let expected = SystemTimeDTO(
            receiveTime: Date(timeIntervalSince1970: 1_704_164_645), respondTime: Date(timeIntervalSince1970: 1_704_164_646),
        )
        let (new, newTransport) = makeClient(path: "/System/Time", .json(
            #"{"ReceiveTime":"2024-01-02T03:04:05.0000000Z","RespondTime":"2024-01-02T03:04:06.0000000Z"}"#,
        ))
        #expect(try await new.systemTime() == expected)
        #expect(newTransport.requests.count == 1)
        let (old, oldTransport) = makeClient(path: "/GetUtcTime", .json(
            #"{"RequestReceptionTime":"2024-01-02T03:04:05.0000000Z","ResponseTransmissionTime":"2024-01-02T03:04:06.0000000Z"}"#,
        ))
        #expect(try await old.systemTime() == expected)
        #expect(oldTransport.requests.map { $0.url?.path } == ["/jf/System/Time", "/jf/GetUtcTime"])
        #expect(expected.utcTime == expected.respondTime)

        let (failing, failingTransport) = makeClient { _ in .status(500) }
        await #expect(throws: JellyfinAPIError.self) { try await failing.systemTime() }
        #expect(failingTransport.requests.count == 1)
    }

    @Test func users() async throws {
        let (me, meTransport) = makeClient(path: "/Users/Me", .json(#"{"Id":"u","Name":"N","PrimaryImageTag":"t"}"#))
        #expect(try await me.currentUser() == JellyfinUser(id: "u", name: "N", primaryImageTag: "t"))
        #expect(meTransport.requests.map(hasToken) == [true])
        let (list, listTransport) = makeClient(path: "/Users/Public", .json(#"[{"Id":"1","Name":"A"},{"Id":"2","Name":null}]"#))
        #expect(try await list.publicUsers() == [JellyfinUser(id: "1", name: "A"), JellyfinUser(id: "2", name: "")])
        #expect(listTransport.requests.map(hasToken) == [false])
    }

    /// The server answers 401 then, which must not look like the end of the user's own login.
    @Test func quickConnectTurnedOffDoesNotEndTheLogin() async {
        let (client, transport) = makeClient { $0.url?.path == "/jf/QuickConnect/Enabled" ? .json("false") : .status(401) }
        let unauthorized = OSAllocatedUnfairLock(initialState: 0)
        client.setOnUnauthorized { _ in unauthorized.withLock { $0 += 1 } }
        await #expect(throws: JellyfinAPIError.quickConnectDisabled) { try await client.authorizeQuickConnect(code: "1") }
        #expect(transport.requests.count == 1)
        #expect(unauthorized.withLock { $0 } == 0)
    }

    /// Quick Connect is turned off after the server said that it is on.
    @Test func quickConnectTurnedOffMeanwhileDoesNotEndTheLogin() async {
        let (client, transport) = makeClient { $0.url?.path == "/jf/QuickConnect/Enabled" ? .json("true") : .status(401) }
        let unauthorized = OSAllocatedUnfairLock(initialState: 0)
        client.setOnUnauthorized { _ in unauthorized.withLock { $0 += 1 } }
        await #expect(throws: JellyfinAPIError.unauthorized) { try await client.authorizeQuickConnect(code: "1") }
        #expect(transport.requests.map(route) == [
            "GET https://a.example/jf/QuickConnect/Enabled", "POST https://a.example/jf/QuickConnect/Authorize",
        ])
        #expect(unauthorized.withLock { $0 } == 0)

        await #expect(throws: JellyfinAPIError.unauthorized) { try await client.currentUser() }
        #expect(unauthorized.withLock { $0 } == 1, "other requests still report it")
    }

    @Test func quickConnectCodeIsAuthorizedAsTheCurrentUser() async throws {
        let (client, transport) = makeClient { _ in .json("true") }
        #expect(try await client.authorizeQuickConnect(code: "123456"))
        #expect(transport.requests.map(hasToken) == [false, true])
        let (unknown, _) = makeClient(path: "/QuickConnect/Enabled", .json("true"))
        await #expect(throws: JellyfinAPIError.notFound) { try await unknown.authorizeQuickConnect(code: "0") }
    }

    @Test(arguments: ["", "null", "tru", "{}", "[true]", "1", #""true""#, "<html></html>"])
    func quickConnectCodeIsNotSentWithoutAClearYes(body: String) async {
        let (client, transport) = makeClient { $0.httpMethod == "GET" ? .json(body) : .json("true") }
        await #expect {
            try await client.authorizeQuickConnect(code: "1")
        } throws: { error in
            if case .decodingError = error as? JellyfinAPIError { true } else { false }
        }
        #expect(transport.requests.map(route) == ["GET https://a.example/jf/QuickConnect/Enabled"])
    }

    /// The login changes while the server is asked whether Quick Connect is on. Signing in again counts as a change.
    @Test(arguments: [
        { $0.activate(account("other", server: "https://b.example"), accessToken: "other") },
        { $0.activate(account("u", server: "https://a.example/jf"), accessToken: "tok") },
        { $0.deactivate() },
    ] as [@Sendable (JellyfinClient) -> Void], ["true", "false", "null"])
    func quickConnectCodeIsNotSentAsAnotherLogin(change: @escaping @Sendable (JellyfinClient) -> Void, body: String) async {
        let holder = OSAllocatedUnfairLock<JellyfinClient?>(initialState: nil)
        let (client, transport) = makeClient { request in
            if request.httpMethod == "GET", let client = holder.withLock({ $0 }) { change(client) }
            return .json(request.httpMethod == "GET" ? body : "true")
        }
        holder.withLock { $0 = client }
        await #expect(throws: JellyfinAPIError.cancelled) { try await client.authorizeQuickConnect(code: "1") }
        #expect(client.sessionEpoch == 1)
        #expect(transport.requests.map(route) == ["GET https://a.example/jf/QuickConnect/Enabled"])
    }

    /// Covers a change after the last check: the code still goes out as the login that started.
    @Test func requestKeepsTheLoginItIsSentAs() async throws {
        let (client, transport) = makeClient { _ in .json("true") }
        let session = client.session
        client.activate(account("other", server: "https://b.example"), accessToken: "other")
        #expect(try await client.send(JellyfinUserRequests.AuthorizeQuickConnect(code: "1"), as: session))
        #expect(transport.requests.map(route) == ["POST https://a.example/jf/QuickConnect/Authorize"])
        #expect(transport.requests.map(hasToken) == [true])
    }

    @Test func library() async throws {
        let page = StubResponse.json(#"{"Items":[{"Id":"1"}],"TotalRecordCount":1,"StartIndex":0}"#)
        let expected = QueryResult(items: [BaseItemDTO(id: "1")], totalRecordCount: 1)
        #expect(try await makeClient(path: "/UserViews", page).0.userViews(userId: "u") == expected)
        #expect(try await makeClient(path: "/Items", page).0.items(JellyfinItemsQuery(limit: 1)) == expected)
        #expect(try await makeClient(path: "/UserItems/Resume", page).0.resumeItems(mediaTypes: ["Video"]) == expected)
        #expect(try await makeClient(path: "/Items/Latest", .json(#"[{"Id":"1"}]"#)).0.latestItems(limit: 1) == expected.items)
        #expect(try await makeClient(path: "/Items/1", .json(#"{"Id":"1"}"#)).0.item(id: "1", userId: "u") == expected.items[0])
        let images = try await makeClient(path: "/Items/1/Images", .json(#"[{"ImageType":"Primary"}]"#)).0.itemImages(itemId: "1")
        #expect(images.map(\.imageType) == ["Primary"])
    }

    @Test func userData() async throws {
        let (client, transport) = makeClient { _ in .json(#"{"IsFavorite":true,"Key":"k"}"#) }
        var expected = UserItemDataDTO()
        expected.isFavorite = true
        expected.key = "k"
        let operations: [(route: String, call: () async throws -> UserItemDataDTO?)] = [
            ("GET /UserItems/i/UserData", { try await client.userItemData(itemId: "i", userId: "u") }),
            ("POST /UserItems/i/UserData", {
                try await client.updateUserItemData(itemId: "i", userId: "u", .init(isFavorite: true))
            }),
            ("POST /UserFavoriteItems/i", { try await client.markFavorite(itemId: "i", userId: "u") }),
            ("DELETE /UserFavoriteItems/i", { try await client.unmarkFavorite(itemId: "i", userId: "u") }),
            ("POST /UserPlayedItems/i", { try await client.markPlayed(itemId: "i", userId: "u") }),
            ("DELETE /UserPlayedItems/i", { try await client.unmarkPlayed(itemId: "i", userId: "u") }),
        ]
        for (index, operation) in operations.enumerated() {
            #expect(try await operation.call() == expected)
            #expect(transport.requests.count == index + 1)
            let sent = try #require(transport.requests.last)
            #expect(route(sent) == operation.route.replacing(" ", with: " https://a.example/jf"))
        }
        #expect(transport.requests.allSatisfy { $0.url?.query() == "userId=u" && hasToken($0) })
        #expect(try json(transport.requests[1]) == ["IsFavorite": true])
    }

    @Test func userDataMayBeMissing() async throws {
        let (client, _) = makeClient { _ in .status(204) }
        #expect(try await client.userItemData(itemId: "i") == nil)
        #expect(try await client.markPlayed(itemId: "i") == nil)
    }

    @Test func unsafeIdIsNeverSent() async {
        let (client, transport) = makeClient { _ in .status(204) }
        await #expect(throws: JellyfinRequestError.invalidPathSegment) { try await client.markPlayed(itemId: "../Users") }
        await #expect(throws: JellyfinRequestError.invalidPathSegment) { try await client.item(id: "") }
        #expect(transport.requests.isEmpty)
    }
}
