import Foundation
@testable import JellyfinSDK
import Testing

struct WireDateTests {
    @Test(arguments: [
        ("2023-11-30T12:34:56Z", 0.0), ("2023-11-30T12:34:56.1Z", 0.1), ("2023-11-30T12:34:56.12Z", 0.12),
        ("2023-11-30T12:34:56.123Z", 0.123), ("2023-11-30T12:34:56.1234Z", 0.1234),
        ("2023-11-30T12:34:56.12345Z", 0.12345), ("2023-11-30T12:34:56.123456Z", 0.123456),
        ("2023-11-30T12:34:56.1234567Z", 0.1234567),
        // Without a time zone: UTC.
        ("2023-11-30T12:34:56", 0), ("2023-11-30T12:34:56.1234567", 0.1234567),
        ("2023-11-30T14:34:56+02:00", 0), ("2023-11-30T14:34:56+0200", 0), ("2023-11-30T14:34:56+02", 0),
        ("2023-11-30T10:34:56-02", 0), ("2023-11-30T14:34:56.1234567+02", 0.1234567),
        ("2023-11-30T07:04:56.1234567-05:30", 0.1234567),
    ])
    func serverTimestampsAreRead(text: String, fraction: Double) throws {
        let date = try #require(JellyfinJSON.date(from: text))
        #expect(abs(date.timeIntervalSince1970 - (1_701_347_696 + fraction)) < 0.000001)
    }

    @Test(arguments: [
        "", "not a date", "2023-11-30", "2023-11-30T12:34:56Zgarbage", "2023-11-30T12:34:56junk", "2023-11-30T12:34:56+",
        "2023-11-30T12:34:56.123+invalid", "2023-11-30T12:34:56Z ", " 2023-11-30T12:34:56Z", "2023-11-30T12:34:56Z+02",
    ])
    func anythingElseIsRejected(text: String) {
        #expect(JellyfinJSON.date(from: text) == nil)
        #expect(throws: DecodingError.self) { try JellyfinJSON.decoder.decode([Date].self, from: JSONEncoder().encode([text])) }
    }

    @Test func minimumServerDateSurvives() throws {
        let date = try #require(JellyfinJSON.date(from: "0001-01-01T00:00:00.0000000Z"))
        #expect(JellyfinJSON.string(from: date) == "0001-01-01T00:00:00.000Z")
    }
}

struct WireHeaderTests {
    @Test func authorizationValuesKeepOnlyUnreservedCharacters() {
        let metadata = TestMetadata(
            clientName: "A/b=c;d~e", clientVersion: "1.0-rc_1", deviceName: "iPhoneの太郎", deviceId: "+%\"\\",
        )
        let header = metadata.authorizationHeader(accessToken: "a b/+")
        #expect(header == #"MediaBrowser Client="A%2Fb%3Dc%3Bd~e", Device="iPhone%E3%81%AE%E5%A4%AA%E9%83%8E", "#
            + #"DeviceId="%2B%25%22%5C", Version="1.0-rc_1", Token="a%20b%2F%2B""#)
    }

    @Test(arguments: [
        ("Jellyfin iOS", "1.0.0", "Jellyfin-iOS/1.0.0"), ("A/B (x)", "1.0 (42)", "A-B-x/1.0-42"),
        ("Kotatsu太郎", "1\r\nX: y", "Kotatsu/1-X-y"), ("炬燵", " ", "JellyfinSDK/1.0.0"),
        // The Kelvin sign equals "K" as a `Character`.
        ("\u{212A}otatsu", "1", "otatsu/1"),
    ])
    func userAgentIsAlwaysAProductToken(name: String, version: String, expected: String) {
        #expect(TestMetadata(clientName: name, clientVersion: version).userAgent == expected)
    }

    @Test(arguments: ["", "  \n"])
    func blankMetadataIsReplaced(blank: String) {
        let test = TestDefaults()
        test.defaults.set(blank, forKey: "id")
        let metadata = DefaultJellyfinDeviceMetadataProvider(
            clientName: blank, deviceIdKey: "id", clientVersion: blank, deviceName: blank, defaults: test.defaults,
        )
        for value in [metadata.clientName, metadata.clientVersion, metadata.deviceName, metadata.deviceId] {
            #expect(value.nonEmpty != nil)
        }
        #expect(test.defaults.string(forKey: "id") == metadata.deviceId)
        #expect(!metadata.authorizationHeader(accessToken: nil).contains(#""""#))
    }
}

struct WireRetryAfterTests {
    /// Sun, 06 Nov 1994 08:49:37 GMT
    private let date = Date(timeIntervalSince1970: 784_111_777)

    @Test(arguments: [
        "Sun, 06 Nov 1994 08:49:37 GMT", "Sunday, 06-Nov-94 08:49:37 GMT", "Sun Nov  6 08:49:37 1994",
    ])
    func datesAreRelativeToNow(value: String) {
        #expect(JellyfinRetryAfter.seconds(from: value, now: date.addingTimeInterval(-90)) == 90)
        #expect(JellyfinRetryAfter.seconds(from: value, now: date.addingTimeInterval(90)) == 0)
    }

    @Test(arguments: [("120", 120.0), (" 0 ", 0), ("-1", nil), ("inf", nil), ("nan", nil), ("soon", nil), ("", nil)])
    func secondsAndUnreadableValues(value: String, expected: TimeInterval?) {
        #expect(JellyfinRetryAfter.seconds(from: value, now: date) == expected)
    }

    @Test func statusesThatCarryIt() throws {
        for (header, expected) in [("30", 30.0), ("Sun, 06 Nov 1994 08:49:37 GMT", 10)] {
            func error(_ status: Int) throws -> JellyfinAPIError {
                let response = HTTPURLResponse(
                    url: url("https://a.example"), statusCode: status, httpVersion: nil, headerFields: ["Retry-After": header],
                )
                return try JellyfinAPIError(response: #require(response), now: date.addingTimeInterval(-10))
            }
            #expect(try error(503) == .serviceUnavailable(retryAfter: expected))
            #expect(try error(429) == .rateLimited(retryAfter: expected))
            #expect(try error(410) == .endpointObsolete)
        }
        #expect(JellyfinAPIError.serviceUnavailable(retryAfter: 1).errorDescription == "The server is not ready yet.")
        #expect(JellyfinAPIError.endpointObsolete.errorDescription == "The server no longer supports this request.")
    }
}

struct WireImageURLTests {
    private let base = url("https://a.example/jf")
    private var builder: JellyfinImageURLBuilder {
        JellyfinImageURLBuilder(serverURL: base)
    }

    @Test func userImageUsesTheCurrentEndpoint() {
        #expect(builder.userImage(userId: "u")?.absoluteString == "https://a.example/jf/UserImage?userId=u")
        #expect(builder.userImage(userId: "u&x", tag: "t+1", format: .webp)?.absoluteString
            == "https://a.example/jf/UserImage?format=Webp&tag=t%2B1&userId=u%26x")
        #expect(builder.userImage(userId: "u", maxWidth: 100, quality: 90)?.query == "maxWidth=100&quality=90&userId=u")
        #expect(builder.userImage(userId: " ") == nil)
    }

    @Test func everyImageOptionIsSent() {
        let options = JellyfinImageURLBuilder.ImageOptions(
            maxWidth: 1, maxHeight: 2, width: 3, height: 4, quality: 5, fillWidth: 6, fillHeight: 7, tag: "t", format: .png,
            percentPlayed: 12.5, unplayedCount: 8, blur: 9, backgroundColor: "#fff", foregroundLayer: "f", imageIndex: 0,
        )
        #expect(builder.itemImage(itemId: "1", type: .boxRear, options: options)?.absoluteString
            == "https://a.example/jf/Items/1/Images/BoxRear?backgroundColor=%23fff&blur=9&fillHeight=7&fillWidth=6"
            + "&foregroundLayer=f&format=Png&height=4&imageIndex=0&maxHeight=2&maxWidth=1&percentPlayed=12.5&quality=5&tag=t"
            + "&unplayedCount=8&width=3")
        #expect(builder.itemImage(itemId: "1", options: .init())?.absoluteString
            == "https://a.example/jf/Items/1/Images/Primary")
    }

    @Test func negativeIndexIsRefused() {
        #expect(builder.itemImage(itemId: "1", type: .backdrop, index: -1) == nil)
        #expect(builder.itemImage(itemId: "1", type: .backdrop, options: .init(imageIndex: -1)) == nil)
        #expect(builder.itemImage(itemId: "1", type: .backdrop, index: 0)?.path == "/jf/Items/1/Images/Backdrop/0")
    }

    @Test func namesMatchTheServer() {
        #expect(JellyfinImageURLBuilder.ImageType.allCases.map(\.rawValue) == [
            "Primary", "Art", "Backdrop", "Banner", "Logo", "Thumb", "Disc", "Box", "Screenshot", "Menu", "Chapter", "BoxRear",
            "Profile",
        ])
        #expect(JellyfinImageURLBuilder.ImageFormat.allCases.map(\.rawValue) == ["Bmp", "Gif", "Jpg", "Png", "Webp", "Svg"])
    }

    @Test(arguments: [
        ("https://a.example/jf/", "wss://a.example/jf/socket"), ("http://nas:8096", "ws://nas:8096/socket"),
    ])
    func webSocketURL(server: String, expected: String) {
        let socket = JellyfinImageURLBuilder.webSocketURL(baseURL: url(server), accessToken: "t+k", deviceId: "d 1")
        #expect(socket?.absoluteString == expected + "?ApiKey=t%2Bk&deviceId=d%201")
        #expect(socket.map(JellyfinLogRedactor.redactedURL)?.contains("t%2Bk") == false)
    }

    @Test func webSocketNeedsServerTokenAndDevice() {
        for (server, token, device) in [("ftp://x", "t", "d"), ("https://x", "", "d"), ("https://x", "t", " ")] {
            #expect(JellyfinImageURLBuilder.webSocketURL(baseURL: url(server), accessToken: token, deviceId: device) == nil)
        }
    }
}
