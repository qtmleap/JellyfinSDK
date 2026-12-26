import Alamofire
import Foundation
@testable import JellyfinSDK
import Testing

private struct Endpoint: JellyfinRequestType {
    var path = "/Items"
    var method = HTTPMethod.get
    var queryItems: [URLQueryItem] = []
    var body = JellyfinRequestBody.none
    var headers: HTTPHeaders = [:]
    var timeoutInterval: TimeInterval?
}

struct JellyfinRequestTypeTests {
    private let base = url("https://a.example/jf/")

    @Test(arguments: [HTTPMethod.get, .delete, .post])
    func bodylessRequestHasNoContentType(method: HTTPMethod) throws {
        let endpoint = Endpoint(method: method, headers: ["Content-Type": "application/json", "X-Extra": "1"])
        let request = try endpoint.asURLRequest(baseURL: base)
        #expect(request.httpBody == nil)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == nil)
        #expect(request.value(forHTTPHeaderField: "X-Extra") == "1")

        let authorized = JellyfinAuthInterceptor(metadata: TestMetadata(), accessToken: "t").authorized(request)
        #expect(authorized.value(forHTTPHeaderField: "Content-Type") == nil)
    }

    @Test func bodyIsSentAsJSON() throws {
        let encoded = try Endpoint(method: .post, body: .encodable(["a": 1])).asURLRequest(baseURL: base)
        #expect(bodyText(encoded) == #"{"a":1}"#)
        #expect(encoded.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let raw = try Endpoint(method: .post, body: .json(["b": [1, "x"]])).asURLRequest(baseURL: base)
        #expect(bodyText(raw) == #"{"b":[1,"x"]}"#)
        #expect(throws: JellyfinRequestError.invalidBody) { try JellyfinRequestBody.json(["d": Date()]) }
    }

    @Test func queryIsSortedAndPlusIsEscaped() throws {
        let items = [URLQueryItem(name: "z", value: "a+b c&d"), URLQueryItem(name: "a", value: "é")]
        let request = try Endpoint(queryItems: items).asURLRequest(baseURL: base)
        #expect(request.url?.absoluteString == "https://a.example/jf/Items?a=%C3%A9&z=a%2Bb%20c%26d")
    }

    @Test func defaultsDescribeLiveState() throws {
        let request = try Endpoint().asURLRequest(baseURL: base)
        #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
        #expect(try Endpoint(timeoutInterval: 7).asURLRequest(baseURL: base).timeoutInterval == 7)
        #expect(Endpoint().requiresAuth)
    }

    @Test func segmentIsEscapedExactlyOnce() throws {
        #expect(try JellyfinPath.segment("a b?c#d%e") == "a%20b%3Fc%23d%25e")
        #expect(try JellyfinPath.build("Audio", "日 本", "Lyrics") == "/Audio/%E6%97%A5%20%E6%9C%AC/Lyrics")
        let path = try JellyfinPath.build("Items", "50% off")
        #expect(try Endpoint(path: path).asURLRequest(baseURL: base).url?.absoluteString
            == "https://a.example/jf/Items/50%25%20off")
    }

    @Test(arguments: ["", ".", "..", "a/b", "a\\b", "%2e%2e", "%2E", "%252e", "a%2fb", "a%5Cb", "%252f"])
    func segmentThatCouldLeaveTheEndpointIsRejected(raw: String) {
        #expect(throws: JellyfinRequestError.invalidPathSegment) { try JellyfinPath.segment(raw) }
    }

    @Test(arguments: [
        "", "/", "/a//b", "/a/", "/a/../b", "/a/%2e%2e", "/a?b=c", "/a#b", "/a b", "/a%", "/a%2", "/a%zz", "/日本", "/a%2fb",
        "//evil.example/x",
    ])
    func pathThatIsNotEncodedIsRejected(path: String) {
        #expect(throws: JellyfinRequestError.invalidPath) { try Endpoint(path: path).asURLRequest(baseURL: base) }
    }

    @Test func missingLeadingSlashIsAdded() throws {
        #expect(try Endpoint(path: "Items/1").asURLRequest(baseURL: base).url?.path == "/jf/Items/1")
    }

    @Test func credentialsInTheBaseURLAreDropped() throws {
        let request = try Endpoint().asURLRequest(baseURL: url("https://u:p@a.example"))
        #expect(request.url?.absoluteString == "https://a.example/Items")
        #expect(throws: JellyfinAPIError.invalidServerURL) { try Endpoint().asURLRequest(baseURL: url("ftp://x")) }
    }
}

struct JellyfinHeaderTests {
    @Test func authorizationHeaderNamesClientAndToken() {
        #expect(TestMetadata().authorizationHeader(accessToken: "abc") == #"MediaBrowser Client="TestClient", "#
            + #"Device="Test Device", DeviceId="device-1", Version="1.2.3", Token="abc""#)
        #expect(!TestMetadata().authorizationHeader(accessToken: "").contains("Token"))
    }

    @Test func deviceNameCannotBreakTheHeader() {
        let metadata = TestMetadata(deviceName: "太郎\", Token=\"x\r\n+%")
        let header = metadata.authorizationHeader(accessToken: nil)
        #expect(header.contains(#"Device="%E5%A4%AA%E9%83%8E%22%2C Token=%22x%0D%0A%2B%25""#))
    }

    @Test func deviceIdIsKeptBetweenLaunches() {
        let test = TestDefaults()
        let first = DefaultJellyfinDeviceMetadataProvider(clientName: "A", deviceIdKey: "k", defaults: test.defaults)
        let second = DefaultJellyfinDeviceMetadataProvider(clientName: "A", deviceIdKey: "k", defaults: test.defaults)
        #expect(first == second)
        #expect(test.defaults.string(forKey: "k") == first.deviceId)
        test.defaults.set("existing", forKey: "device.id")
        let migrated = DefaultJellyfinDeviceMetadataProvider(
            clientName: "A", deviceIdKey: "device.id", defaults: test.defaults,
        )
        #expect(migrated.deviceId == "existing")
    }
}

struct JellyfinJSONTests {
    @Test(arguments: [
        ("2024-01-02T03:04:05Z", 1_704_164_645.0), ("2024-01-02T03:04:05.1230000Z", 1_704_164_645.123),
        ("2024-01-02T12:04:05.5+09:00", 1_704_164_645.5),
    ])
    func datesWithAndWithoutFractions(text: String, seconds: Double) throws {
        let date = try #require(try JellyfinJSON.decoder.decode([Date].self, from: Data("[\"\(text)\"]".utf8)).first)
        #expect(abs(date.timeIntervalSince1970 - seconds) < 0.0005)
    }

    @Test func datesKeepTheirMilliseconds() throws {
        for milliseconds in [0.001, 0.123, 0.999] {
            let date = Date(timeIntervalSince1970: 1_704_164_645 + milliseconds)
            let text = try String(data: JellyfinJSON.encoder.encode([date]), encoding: .utf8)
            #expect(text == String(format: "[\"2024-01-02T03:04:05.%03dZ\"]", Int((milliseconds * 1000).rounded())))
        }
    }
}

struct JellyfinImageURLBuilderTests {
    private let builder = JellyfinImageURLBuilder(serverURL: url("https://a.example/jf"))

    @Test func imageURLs() {
        #expect(builder.itemImage(itemId: "1", tag: "t", maxWidth: 300, quality: 90)?.absoluteString
            == "https://a.example/jf/Items/1/Images/Primary?maxWidth=300&quality=90&tag=t")
        #expect(builder.itemImage(itemId: "1", type: .backdrop, index: 2)?.absoluteString
            == "https://a.example/jf/Items/1/Images/Backdrop/2")
        #expect(builder.userImage(userId: "u")?.absoluteString == "https://a.example/jf/Users/u/Images/Primary")
        #expect(builder.itemImage(itemId: "../x") == nil)
    }

    @Test func streamURLUsesTheModernKeyOnly() {
        let items = [URLQueryItem(name: "api_key", value: "old"), URLQueryItem(name: "static", value: "true")]
        let stream = builder.authenticatedURL(path: "/Audio/1/universal", queryItems: items, accessToken: "tok")
        #expect(stream?.absoluteString == "https://a.example/jf/Audio/1/universal?ApiKey=tok&static=true")
    }
}
