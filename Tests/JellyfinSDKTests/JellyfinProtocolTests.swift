import Alamofire
import Foundation
@testable import JellyfinSDK
import JellyfinSDKTesting
import Testing

/// Builds the request, and describes it as `METHOD /path?query`.
private func line(_ request: some JellyfinRequestType) throws -> String {
    let built = try request.asURLRequest(baseURL: url("https://a.example/jf"))
    let target = try #require(built.url?.absoluteString.dropFirst("https://a.example/jf".count))
    return "\(built.httpMethod ?? "") \(target)"
}

private func decode<Value: Decodable>(_ type: Value.Type, _ json: String) throws -> Value {
    try JellyfinJSON.decoder.decode(type, from: Data(json.utf8))
}

/// The keys and values a value is sent as.
private func object(_ value: some Encodable) throws -> NSDictionary {
    try #require(JSONSerialization.jsonObject(with: JellyfinJSON.encoder.encode(value)) as? NSDictionary)
}

private func object(json: String) throws -> NSDictionary {
    try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
}

struct JellyfinProtocolRouteTests {
    @Test func systemAndUserRoutes() throws {
        #expect(try line(JellyfinSystemRequests.SystemPing()) == "GET /System/Ping")
        #expect(try line(JellyfinSystemRequests.GetSystemInfo()) == "GET /System/Info")
        #expect(try line(JellyfinSystemRequests.GetSystemTime()) == "GET /System/Time")
        #expect(try line(JellyfinSystemRequests.GetUtcTime()) == "GET /GetUtcTime")
        #expect(try line(JellyfinUserRequests.GetCurrentUser()) == "GET /Users/Me")
        #expect(try line(JellyfinUserRequests.GetPublicUsers()) == "GET /Users/Public")
        #expect(try line(JellyfinUserRequests.AuthorizeQuickConnect(code: "12 3&4"))
            == "POST /QuickConnect/Authorize?code=12%203%264")
    }

    @Test func libraryRoutes() throws {
        typealias Requests = JellyfinLibraryRequests
        #expect(try line(Requests.GetUserViews(userId: "u")) == "GET /UserViews?userId=u")
        #expect(try line(Requests.GetUserViews()) == "GET /UserViews")
        #expect(try line(Requests.GetItem(itemId: "i 1", userId: "u")) == "GET /Items/i%201?userId=u")
        #expect(try line(Requests.GetItemImages(itemId: "i")) == "GET /Items/i/Images")
        #expect(try line(Requests.GetLatestItems(userId: "u", parentId: "p", limit: 5, includeItemTypes: ["Movie", "Episode"]))
            == "GET /Items/Latest?includeItemTypes=Movie,Episode&limit=5&parentId=p&userId=u")
        #expect(try line(Requests.GetResumeItems(userId: "u", limit: 5, mediaTypes: ["Video"], includeItemTypes: ["Movie"]))
            == "GET /UserItems/Resume?includeItemTypes=Movie&limit=5&mediaTypes=Video&userId=u")
    }

    @Test func userDataRoutes() throws {
        typealias Requests = JellyfinUserDataRequests
        #expect(try line(Requests.GetUserItemData(itemId: "i", userId: "u")) == "GET /UserItems/i/UserData?userId=u")
        #expect(try line(Requests.UpdateUserItemData(itemId: "i", userId: "u", payload: .init()))
            == "POST /UserItems/i/UserData?userId=u")
        #expect(try line(Requests.MarkFavoriteItem(itemId: "i", userId: "u")) == "POST /UserFavoriteItems/i?userId=u")
        #expect(try line(Requests.UnmarkFavoriteItem(itemId: "i", userId: "u")) == "DELETE /UserFavoriteItems/i?userId=u")
        #expect(try line(Requests.MarkPlayedItem(itemId: "i", userId: "u")) == "POST /UserPlayedItems/i?userId=u")
        #expect(try line(Requests.UnmarkPlayedItem(itemId: "i", userId: "u")) == "DELETE /UserPlayedItems/i?userId=u")
        #expect(try line(Requests.MarkPlayedItem(itemId: "i")) == "POST /UserPlayedItems/i")
    }

    @Test func itemsQuerySendsOnlyWhatIsSet() throws {
        #expect(try line(JellyfinLibraryRequests.GetItems(query: JellyfinItemsQuery())) == "GET /Items")
        let query = JellyfinItemsQuery(
            userId: "u", parentId: "p", includeItemTypes: ["Audio", "MusicAlbum"], recursive: true, searchTerm: "a+b",
            sortBy: ["SortName", "Name"], sortOrder: [.descending, .ascending], startIndex: 0, limit: 50,
            fields: ["Overview", "Path"], filters: ["IsFavorite"], genres: ["Folk, World", "Rock"], artistIds: ["a1", "a2"],
            albumIds: ["b1", "b2"], enableImages: false, enableUserData: true,
        )
        let request = try JellyfinLibraryRequests.GetItems(query: query).asURLRequest(baseURL: url("https://a.example"))
        let sent = try #require(request.url)
        #expect(sent.query()?.contains("searchTerm=a%2Bb") == true)
        let items = try #require(URLComponents(url: sent, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") }) == [
            "userId": "u", "parentId": "p", "includeItemTypes": "Audio,MusicAlbum", "recursive": "true", "searchTerm": "a+b",
            "sortBy": "SortName,Name", "sortOrder": "Descending,Ascending", "startIndex": "0", "limit": "50",
            "fields": "Overview,Path", "filters": "IsFavorite", "genres": "Folk, World|Rock", "artistIds": "a1,a2",
            "albumIds": "b1,b2", "enableImages": "false", "enableUserData": "true",
        ])
    }

    @Test(arguments: ["", ".", "..", "../Users", "a/b", "a\\b", "%2e%2e", "%252e%252e", "a%2fb"])
    func idThatCouldReachAnotherEndpointIsRejected(id: String) {
        let builders: [() throws -> any JellyfinRequestType] = [
            { try JellyfinLibraryRequests.GetItem(itemId: id) },
            { try JellyfinLibraryRequests.GetItemImages(itemId: id) },
            { try JellyfinUserDataRequests.GetUserItemData(itemId: id) },
            { try JellyfinUserDataRequests.UpdateUserItemData(itemId: id, payload: .init()) },
            { try JellyfinUserDataRequests.MarkFavoriteItem(itemId: id) },
            { try JellyfinUserDataRequests.UnmarkFavoriteItem(itemId: id) },
            { try JellyfinUserDataRequests.MarkPlayedItem(itemId: id) },
            { try JellyfinUserDataRequests.UnmarkPlayedItem(itemId: id) },
        ]
        for build in builders {
            #expect(throws: JellyfinRequestError.invalidPathSegment) { _ = try build() }
        }
    }
}

struct JellyfinProtocolModelTests {
    /// As a server sends it: more properties than this package knows, and dates with seven digits.
    private static let episode = """
    {"Id":"e1","Name":"Pilot","OriginalTitle":"P","Type":"Episode","CollectionType":"tvshows","Overview":"O",
    "ProductionYear":2024,"PremiereDate":"2024-01-02T03:04:05.1234567Z","DateCreated":"2024-01-02T03:04:05.0000000Z",
    "RunTimeTicks":36000000000,"CommunityRating":8.5,"OfficialRating":"TV-14","IndexNumber":1,"ParentIndexNumber":2,
    "SeriesId":"s","SeriesName":"S","SeasonId":"n","SeasonName":"N","Album":"A","AlbumId":"al","AlbumArtist":"AA",
    "Artists":["x"],"Genres":["g"],"Tags":["t"],"ImageTags":{"Primary":"p"},"BackdropImageTags":["b"],
    "ParentBackdropImageTags":["pb"],"ParentLogoImageTag":"pl","SeriesPrimaryImageTag":"sp",
    "UserData":{"PlaybackPositionTicks":9000000000,"PlayCount":3,"IsFavorite":true,"Played":false,
    "LastPlayedDate":"2024-01-02T03:04:05.5000000Z","UnplayedItemCount":4,"PlayedPercentage":25.5,"Key":"k"},
    "MediaSources":[{"Id":"m","Name":"M","Path":"/m.mkv","Container":"mkv","Size":5000000000,"Bitrate":8000000,
    "RunTimeTicks":36000000000,"SupportsDirectPlay":true,"SupportsDirectStream":true,"SupportsTranscoding":false,
    "TranscodingUrl":"/t","ETag":"et","MediaStreams":[{"Type":"Video","Codec":"hevc","Language":"jpn","DisplayTitle":"4K",
    "Index":0,"IsDefault":true,"IsForced":false,"IsExternal":false,"DeliveryMethod":"Hls","DeliveryUrl":"/d","Channels":6,
    "SampleRate":48000,"BitRate":7000000,"Width":3840,"Height":2160,"VideoRange":"HDR","VideoRangeType":"HDR10",
    "ColorTransfer":"smpte2084"}]}],
    "ChildCount":0,"RecursiveItemCount":7,"Path":"/m.mkv","Container":"mkv"}
    """

    @Test func everyItemPropertyKeepsItsKey() throws {
        let item = try decode(BaseItemDTO.self, Self.episode)
        #expect(item.id == "e1")
        #expect(item.userData?.playbackPositionTicks == 9_000_000_000)
        #expect(item.mediaSources?.first?.size == 5_000_000_000)
        #expect(item.mediaSources?.first?.mediaStreams?.first?.videoRangeType == "HDR10")
        let premiere = try #require(item.premiereDate)
        #expect(abs(premiere.timeIntervalSince1970 - 1_704_164_645.123) < 0.001)

        // Dates are sent with milliseconds; everything else must come back as it was.
        let expected = Self.episode.replacingOccurrences(of: "05.1234567Z", with: "05.123Z")
            .replacingOccurrences(of: "05.0000000Z", with: "05.000Z").replacingOccurrences(of: "05.5000000Z", with: "05.500Z")
        #expect(try object(item) == object(json: expected))
    }

    @Test func onlyTheIdOfAnItemIsRequired() throws {
        #expect(try decode(BaseItemDTO.self, #"{"Id":"1"}"#) == BaseItemDTO(id: "1"))
        #expect(try object(BaseItemDTO(id: "1")) == ["Id": "1"])
        #expect(throws: DecodingError.self) { try decode(BaseItemDTO.self, #"{"Name":"x"}"#) }
        #expect(try decode(UserItemDataDTO.self, "{}") == UserItemDataDTO())
        #expect(try decode(MediaSourceDTO.self, #"{"Id":null,"MediaStreams":null}"#) == MediaSourceDTO())
        #expect(try decode(MediaStreamDTO.self, #"{"Type":null}"#) == MediaStreamDTO())
        #expect(try decode(SystemInfoDTO.self, "{}") == SystemInfoDTO())
    }

    @Test func unknownNamesDoNotBreakAList() throws {
        let json = #"{"Items":[{"Id":"1","Type":"Hologram","Future":{"a":1}},{"Id":"2"}],"TotalRecordCount":90,"StartIndex":10}"#
        let page = try decode(QueryResult<BaseItemDTO>.self, json)
        #expect(page.items.map(\.id) == ["1", "2"])
        #expect(page.items.first?.type == "Hologram")
        #expect(page.totalRecordCount == 90)
        #expect(page.startIndex == 10)
        #expect(try decode(QueryResult<BaseItemDTO>.self, #"{"Items":null}"#) == QueryResult(items: [], totalRecordCount: 0))
    }

    @Test func imageInfoAndSystemInfoKeepTheirKeys() throws {
        let image = #"{"ImageType":"Backdrop","ImageIndex":1,"ImageTag":"t","Width":2,"Height":3,"BlurHash":"h","Size":4}"#
        #expect(try object(decode(ImageInfoDTO.self, image)) == object(json: image))
        let info = """
        {"Id":"s","ServerName":"S","Version":"10.11.0","ProductName":"Jellyfin Server","LocalAddress":"http://l",
        "StartupWizardCompleted":true,"HasPendingRestart":false,"SupportsLibraryMonitor":true}
        """
        #expect(try object(decode(SystemInfoDTO.self, info)) == object(json: info))
    }

    @Test func updateSendsOnlyTheChanges() throws {
        #expect(try object(UpdateUserItemDataPayload(played: false)) == ["Played": false])
        let all = UpdateUserItemDataPayload(
            playbackPositionTicks: 1, playCount: 2, isFavorite: true, played: true,
            lastPlayedDate: Date(timeIntervalSince1970: 1_704_164_645), likes: false, rating: 7.5,
        )
        #expect(try object(all) == object(json: """
        {"PlaybackPositionTicks":1,"PlayCount":2,"IsFavorite":true,"Played":true,
        "LastPlayedDate":"2024-01-02T03:04:05.000Z","Likes":false,"Rating":7.5}
        """))
    }
}
