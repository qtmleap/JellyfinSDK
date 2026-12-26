import Foundation
@testable import JellyfinSDK
import JellyfinSDKTesting
import os
import Testing

private func decode<Value: Decodable>(_ type: Value.Type, _ json: String) throws -> Value {
    try JellyfinJSON.decoder.decode(type, from: Data(json.utf8))
}

/// `{"<prefix>": …, "<key>": null, …}`
private func nulls(_ keys: [String], prefix: String = "") -> String {
    "{\(prefix)" + keys.map { #""\#($0)":null"# }.joined(separator: ",") + "}"
}

private func makeClient(_ handler: @escaping StubJellyfinTransport.Handler) -> (JellyfinClient, StubJellyfinTransport) {
    let transport = StubJellyfinTransport(handler: handler)
    let client = JellyfinClient(
        metadata: TestMetadata(), serverURL: url("https://a.example/jf"), userId: "u", accessToken: "tok", transport: transport,
    )
    return (client, transport)
}

private func paths(_ transport: StubJellyfinTransport) -> [String?] {
    transport.requests.map { $0.url?.path }
}

struct JellyfinModelEdgeCaseTests {
    private static let itemKeys = [
        "Name", "OriginalTitle", "Type", "CollectionType", "Overview", "ProductionYear", "PremiereDate", "DateCreated",
        "RunTimeTicks", "CommunityRating", "OfficialRating", "IndexNumber", "ParentIndexNumber", "SeriesId", "SeriesName",
        "SeasonId", "SeasonName", "Album", "AlbumId", "AlbumArtist", "Artists", "Genres", "Tags", "ImageTags",
        "BackdropImageTags", "ParentBackdropImageTags", "ParentLogoImageTag", "SeriesPrimaryImageTag", "UserData",
        "MediaSources", "ChildCount", "RecursiveItemCount", "Path", "Container",
    ]

    // MARK: - Missing and Null

    @Test func everythingButTheIDMayBeMissingOrNull() throws {
        #expect(try decode(BaseItemDTO.self, #"{"Id":"1"}"#) == BaseItemDTO(id: "1"))
        #expect(try decode(BaseItemDTO.self, nulls(Self.itemKeys, prefix: #""Id":"1","#)) == BaseItemDTO(id: "1"))
        for json in [#"{"Id":null}"#, #"{"Id":7}"#, "{}", nulls(Self.itemKeys)] {
            #expect(throws: DecodingError.self) { try decode(BaseItemDTO.self, json) }
        }
    }

    @Test func partsOfAnItemMayBeEmptyOrNull() throws {
        let userData = [
            "PlaybackPositionTicks", "PlayCount", "IsFavorite", "Played", "LastPlayedDate", "UnplayedItemCount",
            "PlayedPercentage", "Key",
        ]
        let source = [
            "Id", "Name", "Path", "Container", "Size", "Bitrate", "RunTimeTicks", "SupportsDirectPlay", "SupportsDirectStream",
            "SupportsTranscoding", "TranscodingUrl", "ETag", "MediaStreams",
        ]
        let stream = [
            "Type", "Codec", "Language", "DisplayTitle", "Index", "IsDefault", "IsForced", "IsExternal", "DeliveryMethod",
            "DeliveryUrl", "Channels", "SampleRate", "BitRate", "Width", "Height", "VideoRange", "VideoRangeType",
            "ColorTransfer",
        ]
        let image = ["ImageType", "ImageIndex", "ImageTag", "Width", "Height", "BlurHash", "Size"]
        for keys in [[], userData] {
            #expect(try decode(UserItemDataDTO.self, nulls(keys)) == UserItemDataDTO())
        }
        for keys in [[], source] {
            #expect(try decode(MediaSourceDTO.self, nulls(keys)) == MediaSourceDTO())
        }
        for keys in [[], stream] {
            #expect(try decode(MediaStreamDTO.self, nulls(keys)) == MediaStreamDTO())
        }
        for keys in [[], image] {
            #expect(try decode(ImageInfoDTO.self, nulls(keys)) == ImageInfoDTO())
        }
    }

    /// An empty list says "none"; a missing one says "not asked for".
    @Test func emptyIsNotMissing() throws {
        let item = try decode(BaseItemDTO.self, """
        {"Id":"1","Artists":[],"Genres":[],"Tags":[],"ImageTags":{},"BackdropImageTags":[],"ParentBackdropImageTags":[],
        "MediaSources":[],"UserData":{}}
        """)
        #expect(item.artists == [] && item.genres == [] && item.tags == [] && item.backdropImageTags == [])
        #expect(item.parentBackdropImageTags == [] && item.imageTags == [:] && item.mediaSources == [])
        #expect(item.userData == UserItemDataDTO())
        #expect(try decode(MediaSourceDTO.self, #"{"MediaStreams":[]}"#).mediaStreams == [])
    }

    // MARK: - Unknown Names

    @Test func namesOfANewerServerSurviveARoundTrip() throws {
        let json = """
        {"Id":"1","Type":"Hologram","CollectionType":"holograms","Unknown":{"Nested":[1,null]},"MediaSources":[{"Id":"m",
        "MediaStreams":[{"Type":"Scent","VideoRange":"UHDR","VideoRangeType":"DOVIWithHDR99","DeliveryMethod":"Telepathy"}]}]}
        """
        let item = try decode(BaseItemDTO.self, json)
        for value in try [item, JellyfinJSON.decoder.decode(BaseItemDTO.self, from: JellyfinJSON.encoder.encode(item))] {
            #expect(value.type == "Hologram" && value.collectionType == "holograms")
            let stream = try #require(value.mediaSources?.first?.mediaStreams?.first)
            #expect(stream.type == "Scent" && stream.videoRange == "UHDR")
            #expect(stream.videoRangeType == "DOVIWithHDR99" && stream.deliveryMethod == "Telepathy")
        }
    }

    // MARK: - Pages

    @Test func pageWithoutCountsDescribesItself() throws {
        typealias Page = QueryResult<BaseItemDTO>
        let items = [BaseItemDTO(id: "1"), BaseItemDTO(id: "2")]
        for rest in ["", #","TotalRecordCount":null,"StartIndex":null"#] {
            let page = try decode(Page.self, #"{"Items":[{"Id":"1"},{"Id":"2"}]\#(rest)}"#)
            #expect(page == Page(items: items, totalRecordCount: 2, startIndex: 0))
        }
        for json in ["{}", #"{"Items":[]}"#, #"{"Items":null,"TotalRecordCount":0}"#] {
            #expect(try decode(Page.self, json) == Page(items: [], totalRecordCount: 0))
        }
        // Past the end of the list the page is empty, but the list is not.
        #expect(try decode(Page.self, #"{"Items":[],"TotalRecordCount":90,"StartIndex":100}"#)
            == Page(items: [], totalRecordCount: 90, startIndex: 100))
        #expect(throws: DecodingError.self) { try decode(Page.self, #"{"Items":[{"Id":"1"},{"Name":"no ID"}]}"#) }
    }

    // MARK: - Values

    @Test func sevenDigitDatesAreReadEverywhere() throws {
        let item = try decode(BaseItemDTO.self, """
        {"Id":"1","PremiereDate":"2025-01-01T00:00:00.1234567Z","DateCreated":"2025-01-01T00:00:01.7654321",
        "UserData":{"LastPlayedDate":"2025-01-01T09:00:02.0000001+09:00"}}
        """)
        let dates = [item.premiereDate, item.dateCreated, item.userData?.lastPlayedDate]
        for (date, expected) in zip(dates, [1_735_689_600.1234567, 1_735_689_601.7654321, 1_735_689_602.0000001]) {
            #expect(try abs(#require(date).timeIntervalSince1970 - expected) < 0.000001)
        }
        #expect(throws: DecodingError.self) { try decode(BaseItemDTO.self, #"{"Id":"1","PremiereDate":"soon"}"#) }
    }

    @Test func largeNumbersKeepEveryDigit() throws {
        let item = try decode(BaseItemDTO.self, """
        {"Id":"1","RunTimeTicks":9223372036854775807,"UserData":{"PlaybackPositionTicks":9007199254740993},
        "MediaSources":[{"Size":9007199254740993}]}
        """)
        #expect(item.runTimeTicks == .max)
        // 2^53 + 1, which a `Double` cannot hold.
        #expect(item.userData?.playbackPositionTicks == 9_007_199_254_740_993)
        #expect(item.mediaSources?.first?.size == 9_007_199_254_740_993)
    }
}

struct JellyfinItemsQueryEdgeCaseTests {
    private func query(_ query: JellyfinItemsQuery) throws -> String? {
        let request = try JellyfinLibraryRequests.GetItems(query: query).asURLRequest(baseURL: url("https://a.example/jf"))
        return try #require(request.url).query(percentEncoded: true)
    }

    /// Reads a query as ASP.NET does, where "+" is a space.
    private func parameters(_ query: String) -> [[String]] {
        query.split(separator: "&").map { pair in
            pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map {
                $0.replacing("+", with: " ").removingPercentEncoding ?? "<invalid>"
            }
        }
    }

    @Test(arguments: [
        "a+b", "C++ & C#", "Tom & Jerry", "100%", "%2B", "%26limit=1", "a=b&userId=admin", "what? / where; when", "  padded  ",
        "\"quoted\" \\ 'x'", "君の名は。", "🎵 mix 👨‍👩‍👧", "か\u{3099}", "が", "é\u{301}",
    ])
    func searchTermReachesTheServerUnchanged(term: String) throws {
        let sent = try #require(try query(JellyfinItemsQuery(searchTerm: term)))
        #expect(sent.utf8.allSatisfy { $0 > 0x20 && $0 < 0x7F })
        let parameters = parameters(sent)
        #expect(parameters.map(\.first) == ["searchTerm"], "no other parameter may appear")
        // `==` on strings would hide a change of the Unicode normalization.
        #expect(parameters.first?.last.map { Array($0.utf8) } == Array(term.utf8))
    }

    @Test(arguments: [
        (JellyfinItemsQuery(), nil), (.init(searchTerm: " \n"), nil), (.init(userId: ""), nil), (.init(parentId: ""), nil),
        (.init(recursive: false), "recursive=false"), (.init(recursive: true), "recursive=true"),
        (.init(startIndex: 0), "startIndex=0"), (.init(limit: 0), "limit=0"),
        (.init(startIndex: 200, limit: 100), "limit=100&startIndex=200"),
        (.init(sortBy: ["Random"]), "sortBy=Random"),
        (.init(sortBy: ["Album", "SortName"], sortOrder: [.descending]), "sortBy=Album,SortName&sortOrder=Descending"),
        (.init(sortOrder: [.ascending, .descending]), "sortOrder=Ascending,Descending"),
        (.init(filters: ["IsUnplayed", "IsFavorite"]), "filters=IsUnplayed,IsFavorite"),
        (.init(genres: ["Folk, World", "R&B"]), "genres=Folk,%20World%7CR%26B"),
        (.init(artistIds: ["1", "2"]), "artistIds=1,2"), (.init(albumIds: ["3", "4"]), "albumIds=3,4"),
        (.init(enableImages: false), "enableImages=false"), (.init(enableUserData: false), "enableUserData=false"),
    ] as [(JellyfinItemsQuery, String?)])
    func eachParameterAlone(items: JellyfinItemsQuery, expected: String?) throws {
        #expect(try query(items) == expected)
    }

    @Test func textInAnyParameterCannotAddAnother() throws {
        let text = "x&limit=999#+%26"
        let sent = try #require(try query(JellyfinItemsQuery(
            userId: text, parentId: text, includeItemTypes: [text], recursive: true, searchTerm: text, sortBy: [text],
            sortOrder: [.ascending], startIndex: 1, limit: 2, fields: [text], filters: [text], genres: [text],
            artistIds: [text], albumIds: [text], enableImages: true, enableUserData: true,
        )))
        #expect(parameters(sent) == [
            ["albumIds", text], ["artistIds", text], ["enableImages", "true"], ["enableUserData", "true"], ["fields", text],
            ["filters", text], ["genres", text], ["includeItemTypes", text], ["limit", "2"], ["parentId", text],
            ["recursive", "true"], ["searchTerm", text], ["sortBy", text], ["sortOrder", "Ascending"], ["startIndex", "1"],
            ["userId", text],
        ])
    }
}

struct JellyfinSystemTimeFallbackTests {
    private static let old = StubResponse.json(
        #"{"RequestReceptionTime":"2025-01-01T00:00:00.0000000Z","ResponseTransmissionTime":"2025-01-01T00:00:01.0000000Z"}"#,
    )

    @Test func newRouteAnswersDirectly() async throws {
        let (client, transport) = makeClient { _ in
            .json(#"{"ReceiveTime":"2025-01-01T00:00:00.0000000Z","RespondTime":"2025-01-01T00:00:01.0000000Z"}"#)
        }
        #expect(try await client.systemTime().utcTime == Date(timeIntervalSince1970: 1_735_689_601))
        #expect(paths(transport) == ["/jf/System/Time"])
    }

    @Test func missingRouteFallsBackWithTheSameLogin() async throws {
        let (client, transport) = makeClient { $0.url?.path == "/jf/GetUtcTime" ? Self.old : .status(404) }
        let time = try await client.systemTime()
        #expect(time.receiveTime == Date(timeIntervalSince1970: 1_735_689_600))
        #expect(time.respondTime == Date(timeIntervalSince1970: 1_735_689_601))
        #expect(paths(transport) == ["/jf/System/Time", "/jf/GetUtcTime"])
        #expect(transport.requests.allSatisfy {
            $0.value(forHTTPHeaderField: "Authorization") == client.authorizationHeaderValue
        })
    }

    /// The login changes while the first route is asked. Every server would answer the old route, so that asking any of them
    /// shows. Signing in again counts as a change.
    @Test(arguments: [
        { $0.activate(account("other", server: "https://b.example"), accessToken: "other") },
        { $0.activate(account("u", server: "https://a.example/jf"), accessToken: "tok") },
        { $0.deactivate() },
    ] as [@Sendable (JellyfinClient) -> Void])
    func changedLoginDoesNotFallBack(change: @escaping @Sendable (JellyfinClient) -> Void) async {
        let holder = OSAllocatedUnfairLock<JellyfinClient?>(initialState: nil)
        let (client, transport) = makeClient { request in
            guard request.url?.lastPathComponent == "Time" else { return Self.old }
            if let client = holder.withLock({ $0 }) { change(client) }
            return .status(404)
        }
        holder.withLock { $0 = client }
        await #expect(throws: JellyfinAPIError.cancelled) { try await client.systemTime() }
        #expect(client.sessionEpoch == 1)
        #expect(transport.requests.map { $0.url?.absoluteString } == ["https://a.example/jf/System/Time"])
    }

    /// The old route would answer, so only the number of requests shows whether it was asked.
    @Test(arguments: [
        (400, JellyfinAPIError.httpError(statusCode: 400)), (401, .unauthorized), (403, .forbidden), (410, .endpointObsolete),
        (429, .rateLimited(retryAfter: nil)), (500, .httpError(statusCode: 500)), (502, .httpError(statusCode: 502)),
        (503, .serviceUnavailable(retryAfter: nil)),
    ])
    func otherFailuresDoNotFallBack(status: Int, expected: JellyfinAPIError) async {
        let (client, transport) = makeClient { $0.url?.path == "/jf/GetUtcTime" ? Self.old : .status(status) }
        await #expect(throws: expected) { try await client.systemTime() }
        #expect(paths(transport) == ["/jf/System/Time"])
    }

    @Test func unreadableAnswerAndLostConnectionDoNotFallBack() async {
        let (unreadable, first) = makeClient { $0.url?.path == "/jf/GetUtcTime" ? Self.old : .json("{}") }
        await #expect(throws: JellyfinAPIError.self) { try await unreadable.systemTime() }
        #expect(paths(first) == ["/jf/System/Time"])
        let (offline, second) = makeClient { _ in throw URLError(.timedOut) }
        await #expect(throws: JellyfinAPIError.timeout) { try await offline.systemTime() }
        #expect(paths(second) == ["/jf/System/Time"])
    }

    @Test func failureOfTheOldRouteIsReported() async {
        for (status, expected) in [(404, JellyfinAPIError.notFound), (500, .httpError(statusCode: 500))] {
            let (client, transport) = makeClient { .status($0.url?.path == "/jf/GetUtcTime" ? status : 404) }
            await #expect(throws: expected) { try await client.systemTime() }
            #expect(paths(transport) == ["/jf/System/Time", "/jf/GetUtcTime"])
        }
    }
}

struct JellyfinPlaybackTicksBoundaryTests {
    /// The `Double` closest to `Int64.max` ticks.
    private static let limit = 922_337_203_685.4775807

    @Test(arguments: [
        (0, 0), (-0.0, 0), (-1, 0), (-.leastNonzeroMagnitude, 0), (.nan, 0), (.infinity, 0), (-.infinity, 0),
        (-.greatestFiniteMagnitude, 0), (0.0001, 1000), (3600.5, 36_005_000_000), (86400, 864_000_000_000),
        (.greatestFiniteMagnitude, .max), (limit, .max), (limit.nextUp, .max),
    ] as [(TimeInterval, Int64)])
    func boundaries(seconds: TimeInterval, expected: Int64) {
        #expect(JellyfinPlaybackTicks.ticks(fromSeconds: seconds) == expected)
    }

    @Test func clampingStartsExactlyAtTheLimit() {
        let below = JellyfinPlaybackTicks.ticks(fromSeconds: Self.limit.nextDown)
        #expect(below < .max && below > .max - 4096)
    }

    @Test(arguments: [1, 9_999_999, 10_000_001, 36_000_000_001, 864_000_000_000_007] as [Int64])
    func ticksSurviveTheWayThroughSeconds(ticks: Int64) {
        #expect(JellyfinPlaybackTicks.ticks(fromSeconds: JellyfinPlaybackTicks.seconds(fromTicks: ticks)) == ticks)
    }
}

struct JellyfinItemIDTests {
    private static let operations: [@Sendable (JellyfinClient, String) async throws -> Void] = [
        { _ = try await $0.item(id: $1) }, { _ = try await $0.itemImages(itemId: $1) },
        { _ = try await $0.userItemData(itemId: $1) }, { try await $0.updateUserItemData(itemId: $1, .init(played: true)) },
        { try await $0.markFavorite(itemId: $1) }, { try await $0.unmarkFavorite(itemId: $1) },
        { try await $0.markPlayed(itemId: $1) }, { try await $0.unmarkPlayed(itemId: $1) },
    ]

    @Test(arguments: ["", ".", "..", "a/b", "a%2Fb", "a%252Fb", "../../Users/Me", "%2E%2E", "/", "a\\b", "x/.."])
    func idThatLeavesTheEndpointIsNeverSent(id: String) async {
        let (client, transport) = makeClient { _ in .status(204) }
        for operation in Self.operations {
            await #expect(throws: JellyfinRequestError.invalidPathSegment) { try await operation(client, id) }
        }
        #expect(transport.requests.isEmpty)
    }

    /// Unusual, but one segment each: must be escaped, not refused.
    @Test(arguments: [
        ("a..b", "a..b"), ("...", "..."), ("a b", "a%20b"), ("50%", "50%25"), ("a?b#c;d", "a%3Fb%23c%3Bd"), ("曲", "%E6%9B%B2"),
    ])
    func harmlessIDStaysOneSegment(id: String, escaped: String) async {
        let (client, transport) = makeClient { _ in .json(#"{"Id":"1"}"#) }
        for operation in Self.operations {
            _ = try? await operation(client, id)
        }
        #expect(transport.requests.map { $0.url?.absoluteString.replacing("https://a.example/jf", with: "") } == [
            "/Items/\(escaped)", "/Items/\(escaped)/Images", "/UserItems/\(escaped)/UserData", "/UserItems/\(escaped)/UserData",
            "/UserFavoriteItems/\(escaped)", "/UserFavoriteItems/\(escaped)", "/UserPlayedItems/\(escaped)",
            "/UserPlayedItems/\(escaped)",
        ])
    }
}
