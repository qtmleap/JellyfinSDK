import Foundation
@testable import JellyfinSDK
import Testing

/// SplitMix64: the same "random" values in every run, so that a failure can be repeated.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func text(from pieces: [String], length: ClosedRange<Int>) -> String {
        (0 ..< Int.random(in: length, using: &self)).map { _ in pieces.randomElement(using: &self) ?? "" }.joined()
    }
}

struct JellyfinHeaderFuzzTests {
    private static let pieces = [
        "a", "Z", "9", "-", "_", ".", "~", " ", "\"", ",", "=", ";", "%", "%22", "%2", "+", "\\", "\r", "\n", "\r\n", "\t", "\0",
        "/", ":", "太郎", "ﾃﾚﾋﾞ", "か\u{3099}", "🎧", "👨‍👩‍👧", "é", "\u{202E}", "\u{212A}", "Token=\"x\"", ", Token=",
    ]

    /// Reads the header as the server does: names and quoted values, then URL-decoding, where "+" is a space.
    private func parsed(_ header: String) throws -> [[String]] {
        let scheme = "MediaBrowser "
        try #require(header.hasPrefix(scheme))
        return try header.dropFirst(scheme.count).split(separator: ", ", omittingEmptySubsequences: false).map { part in
            let match = try #require(part.wholeMatch(of: /([A-Za-z]+)="([^"]*)"/), "\(part)")
            let value = String(match.2).replacing("+", with: " ")
            return try [String(match.1), #require(value.removingPercentEncoding)]
        }
    }

    private func expectSurvival(_ text: String) throws {
        let metadata = TestMetadata(clientName: text, clientVersion: text, deviceName: text, deviceId: text)
        let header = metadata.authorizationHeader(accessToken: "t" + text)
        #expect(header.utf8.allSatisfy { (0x20 ... 0x7E).contains($0) }, "\(header)")
        let parts = try parsed(header)
        #expect(parts.map(\.first) == ["Client", "Device", "DeviceId", "Version", "Token"])
        for part in parts {
            let expected = part.first == "Token" ? "t" + text : text
            // `==` on strings would hide a change of the Unicode normalization.
            #expect(part.last.map { Array($0.utf8) } == Array(expected.utf8))
        }
    }

    // MARK: - Authorization

    @Test(arguments: [
        ("太郎のiPhone", "%E5%A4%AA%E9%83%8E%E3%81%AEiPhone"), ("🎧", "%F0%9F%8E%A7"), ("\"", "%22"), (",", "%2C"), ("=", "%3D"),
        (";", "%3B"), ("%", "%25"), ("+", "%2B"), ("\\", "%5C"), ("a\r\nX-Evil: 1", "a%0D%0AX-Evil%3A%201"), ("a b", "a%20b"),
        ("a/b", "a%2Fb"), ("-._~", "-._~"), ("%20", "%2520"),
    ])
    func deviceNameIsEscaped(name: String, expected: String) throws {
        #expect(TestMetadata(deviceName: name).authorizationHeader(accessToken: nil)
            == #"MediaBrowser Client="TestClient", Device="\#(expected)", DeviceId="device-1", Version="1.2.3""#)
        try expectSurvival(name)
    }

    @Test(arguments: 0 ..< 200)
    func anyTextSurvivesTheHeader(seed: UInt64) throws {
        var generator = SeededGenerator(state: seed)
        try expectSurvival(generator.text(from: Self.pieces, length: 1 ... 12))
    }

    @Test(arguments: [nil, "", " ", "\r\n"])
    func blankTokenIsLeftOut(token: String?) throws {
        let parts = try parsed(TestMetadata().authorizationHeader(accessToken: token))
        #expect(parts.map(\.first) == ["Client", "Device", "DeviceId", "Version"])
    }

    // MARK: - User-Agent

    @Test(arguments: [
        ("My App", "2.0", "My-App/2.0"), ("a!#$%&'*+-.^_`|~b", "1", "a!#$%&'*+-.^_`|~b/1"), ("A\r\nEvil: 1", "1", "A-Evil-1/1"),
        ("(\"a\",b;c=d\\e)[f]{g}<h>@i?", "1/2", "a-b-c-d-e-f-g-h-i/1-2"), ("音楽", "一", "JellyfinSDK/1.0.0"),
        ("", "", "JellyfinSDK/1.0.0"), (" App ", "\t3\n", "App/3"), ("🎧Player🎧", "1.0β", "Player/1.0"),
    ])
    func userAgent(name: String, version: String, expected: String) {
        #expect(TestMetadata(clientName: name, clientVersion: version).userAgent == expected)
    }

    @Test(arguments: 0 ..< 200)
    func userAgentIsAlwaysAProduct(seed: UInt64) {
        var generator = SeededGenerator(state: seed)
        let name = generator.text(from: Self.pieces, length: 0 ... 8)
        let version = generator.text(from: Self.pieces, length: 0 ... 8)
        let userAgent = TestMetadata(clientName: name, clientVersion: version).userAgent
        #expect(userAgent.wholeMatch(of: /[!#$%&'*+\-.^_`|~0-9A-Za-z]+\/[!#$%&'*+\-.^_`|~0-9A-Za-z]+/) != nil, "\(userAgent)")
    }

    @Test(arguments: ["", " ", "\r\n\t"])
    func blankMetadataFallsBackToValuesTheServerAccepts(blank: String) throws {
        let test = TestDefaults()
        let metadata = DefaultJellyfinDeviceMetadataProvider(
            clientName: blank, deviceIdKey: "id", clientVersion: blank, deviceName: blank, defaults: test.defaults,
        )
        let parts = try parsed(metadata.authorizationHeader(accessToken: blank))
        #expect(parts.map(\.first) == ["Client", "Device", "DeviceId", "Version"])
        #expect(parts.allSatisfy { $0.last?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false })
        #expect(UUID(uuidString: metadata.deviceId) != nil)
    }
}

struct JellyfinDateMatrixTests {
    /// 2025-01-01T00:00:00Z
    private static let newYear = 1_735_689_600.0

    @Test(arguments: [
        ("", 0), (".5", 0.5), (".123", 0.123), (".123456", 0.123456), (".1234567", 0.1234567), (".9999999", 0.9999999),
        (".0000001", 0.0000001),
    ], [
        // No time zone means UTC.
        ("", 0), ("Z", 0), ("+00:00", 0), ("+02", -7200), ("-05", 18000), ("+09:30", -34200), ("-03:30", 12600),
        ("+14:00", -50400), ("+0530", -19800),
    ])
    func everyPrecisionWithEveryOffset(fraction: (text: String, value: Double), offset: (text: String, seconds: Double)) throws {
        let text = "2025-01-01T00:00:00\(fraction.text)\(offset.text)"
        let date = try JellyfinJSON.decoder.decode(Date.self, from: Data(#""\#(text)""#.utf8))
        #expect(abs(date.timeIntervalSince1970 - (Self.newYear + offset.seconds + fraction.value)) < 0.000001)
    }

    @Test(arguments: [
        ("2024-02-29T23:59:59Z", 1_709_251_199.0), ("2000-02-29T00:00:00Z", 951_782_400), ("1970-01-01T00:00:00Z", 0),
        ("1969-12-31T23:59:59.5Z", -0.5), ("2024-12-31T23:59:59.9999999Z", 1_735_689_599.9999999),
        ("2024-03-01T01:00:00+02:00", 1_709_247_600), ("9999-12-31T23:59:59Z", 253_402_300_799),
    ])
    func calendarEdges(text: String, expected: Double) throws {
        let date = try #require(JellyfinJSON.date(from: text))
        #expect(abs(date.timeIntervalSince1970 - expected) < 0.000001)
    }

    /// .NET's `DateTime.MinValue`, which the server sends for "never".
    @Test(arguments: ["0001-01-01T00:00:00Z", "0001-01-01T00:00:00", "0001-01-01T00:00:00.0000000Z"])
    func minimumDateIsKept(text: String) throws {
        let date = try #require(JellyfinJSON.date(from: text))
        #expect(date < Date(timeIntervalSince1970: -62_000_000_000))
        #expect(JellyfinJSON.string(from: date) == "0001-01-01T00:00:00.000Z")
    }

    @Test(arguments: [
        "", " ", "Z", "2025-01-01T00:00:00Zfoo", "2025-01-01T00:00:00.1234567Zfoo", "2025-01-01T00:00:00Z\n",
        "2025-01-01T00:00:00ZZ", "2025-01-01T00:00:00.Z", "2025-01-01T00:00Z", "2025-01-01", "2025-01-01 00:00:00Z",
        "2025-13-01T00:00:00Z", "2025-00-01T00:00:00Z", "2025-01-32T00:00:00Z", "2025-01-01T00:00:00+99:00",
        "/Date(1735689600000)/", "1735689600",
    ])
    func anythingElseIsRejected(text: String) {
        #expect(JellyfinJSON.date(from: text) == nil)
    }

    /// `Date.ISO8601FormatStyle` alone would read 60 minutes as an hour.
    @Test(arguments: ["", ".5", ".1234567"], [
        "+00:60", "+00:99", "+0060", "-00:60", "-0099", "+05:60", "+24:00", "+2400", "-24:00", "+24", "+05:30:60",
    ])
    func offsetsThatDoNotExistAreRejected(fraction: String, offset: String) {
        #expect(JellyfinJSON.date(from: "2025-01-01T00:00:00\(fraction)\(offset)") == nil)
    }

    @Test(arguments: ["", ".5"], [
        ("+00:59", -3540), ("-0059", 3540), ("+17:59", -64740), ("-17:59", 64740), ("+5:30", -19800), ("+05:30:59", -19859),
    ])
    func offsetsUpToTheLastMinuteAreRead(fraction: String, offset: (text: String, seconds: Double)) throws {
        let date = try #require(JellyfinJSON.date(from: "2025-01-01T00:00:00\(fraction)\(offset.text)"))
        let expected = Self.newYear + offset.seconds + (fraction.isEmpty ? 0 : 0.5)
        #expect(abs(date.timeIntervalSince1970 - expected) < 0.000001)
    }

    /// `Date.ISO8601FormatStyle` alone would carry the excess over: 30 February becomes 2 March.
    @Test(arguments: [
        "2025-02-30T00:00:00Z", "2025-02-29T00:00:00Z", "2025-04-31T00:00:00Z", "2025-02-30T00:00:00.1234567",
        "2025-01-01T25:00:00Z", "1900-02-29T00:00:00Z", "1500-02-29T00:00:00Z", "2025-06-31T00:00:00+02",
        "0000-01-01T00:00:00Z", "2025-01-01T24:00:00Z", "2025-01-01T23:60:00Z", "2025-01-01T23:59:60Z",
    ])
    func datesThatDoNotExistAreRejected(text: String) {
        #expect(JellyfinJSON.date(from: text) == nil)
    }

    @Test(arguments: [(2024, 29), (2025, 28), (2000, 29), (1900, 28)])
    func everyMonthEndsOnItsLastDay(year: Int, february: Int) {
        for (index, days) in [31, february, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31].enumerated() {
            let month = String(format: "%04d-%02d", year, index + 1)
            #expect(JellyfinJSON.date(from: "\(month)-\(days)T23:59:59.9999999Z") != nil, "\(month)")
            #expect(JellyfinJSON.date(from: "\(month)-\(days + 1)T00:00:00Z") == nil, "\(month)")
        }
    }

    @Test(arguments: 0 ..< 100)
    func milliseconds(seed: UInt64) throws {
        var generator = SeededGenerator(state: seed)
        let milliseconds = Int64.random(in: -2_000_000_000_000 ... 4_000_000_000_000, using: &generator)
        let date = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
        let read = try JellyfinJSON.decoder.decode(Date.self, from: JellyfinJSON.encoder.encode(date))
        #expect(Int64((read.timeIntervalSince1970 * 1000).rounded()) == milliseconds)
    }
}

struct JellyfinHostMatrixTests {
    private static let privateHosts = [
        "10.0.0.0", "10.255.255.255", "127.0.0.0", "127.255.255.255", "169.254.0.0", "169.254.255.255", "172.16.0.0",
        "172.31.255.255", "192.168.0.0", "192.168.255.255", "100.64.0.0", "100.127.255.255", "::1", "::ffff:192.168.1.1",
        "::ffff:100.64.0.1", "fe80::1", "febf::1", "fc00::1", "fd12::1", "fdff:ffff::1",
    ]
    private static let publicHosts = [
        "9.255.255.255", "11.0.0.0", "126.255.255.255", "128.0.0.0", "169.253.255.255", "169.255.0.0", "172.15.255.255",
        "172.32.0.0", "192.167.255.255", "192.169.0.0", "100.63.255.255", "100.128.0.0", "::2", "::ffff:8.8.8.8",
        "::ffff:172.32.0.0", "2001:4860:4860::8888", "fe7f::1", "fec0::1", "fbff::1", "fe00::1",
    ]

    /// An address as part of a URL.
    private func authority(_ host: String) -> String {
        (host.contains(":") ? "[\(host)]" : host) + ":8096"
    }

    @Test(arguments: privateHosts)
    func privateAddressMayUseHTTP(host: String) throws {
        #expect(JellyfinServerURL.isLocalOrPrivateHost(host))
        #expect(try JellyfinServerURL.candidateURLs(for: authority(host)).map(\.absoluteString)
            == ["https://\(authority(host))", "http://\(authority(host))"])
    }

    @Test(arguments: publicHosts + ["jellyfin.example.com", "nas.local.example.com", "10.0.0.1.example.com"])
    func publicAddressIsHTTPSOnly(host: String) throws {
        #expect(!JellyfinServerURL.isLocalOrPrivateHost(host))
        #expect(try JellyfinServerURL.candidateURLs(for: authority(host)).map(\.absoluteString) == ["https://\(authority(host))"])
    }

    @Test func linkLocalAddressKeepsItsZone() throws {
        #expect(JellyfinServerURL.isLocalOrPrivateHost("fe80::1%en0"))
        // RFC 6874: "%" itself is escaped in a URL.
        #expect(try JellyfinServerURL.candidateURLs(for: "[fe80::1%en0]:8096").map(\.absoluteString)
            == ["https://[fe80::1%25en0]:8096", "http://[fe80::1%25en0]:8096"])
    }

    @Test(arguments: [
        "https://user:pass@jf.example.com", "http://user:pass@192.168.1.2:8096", "user:pass@nas", "user:pass@nas:8096",
        "user@nas", "https://:@nas", "https://jf.example.com@evil.example", "https://user:pass@nas/jellyfin/web/index.html",
    ])
    func credentialsInTheAddressAreRejected(input: String) {
        #expect(throws: JellyfinAPIError.invalidServerURL) { try JellyfinServerURL.candidateURLs(for: input) }
    }

    @Test(arguments: [
        ("/jellyfin/web/index.html?x=1#y", "/jellyfin"), ("/jellyfin/web/#/home?user:pass@x", "/jellyfin"),
        ("/jellyfin/web", "/jellyfin"), ("/web/index.html", ""), ("/web/jellyfin", "/web/jellyfin"), ("/jellyweb", "/jellyweb"),
        ("/a/b/web/", "/a/b"), ("?x=1", ""), ("/jellyfin//", "/jellyfin"),
    ])
    func pageOfTheWebClientIsRemoved(path: String, expected: String) throws {
        #expect(try JellyfinServerURL.candidateURLs(for: "https://jf.example.com" + path).map(\.absoluteString)
            == ["https://jf.example.com" + expected])
    }
}

struct JellyfinURLBuilderMatrixTests {
    private typealias Builder = JellyfinImageURLBuilder
    private let builder = JellyfinImageURLBuilder(serverURL: url("https://a.example/jf"))

    @Test(arguments: zip(JellyfinImageURLBuilder.ImageType.allCases, [
        "Primary", "Art", "Backdrop", "Banner", "Logo", "Thumb", "Disc", "Box", "Screenshot", "Menu", "Chapter", "BoxRear",
        "Profile",
    ]))
    func everyImageType(type: JellyfinImageURLBuilder.ImageType, name: String) {
        let image = "https://a.example/jf/Items/1/Images/\(name)"
        #expect(Builder.ImageType.allCases.count == 13)
        #expect(builder.itemImage(itemId: "1", type: type)?.absoluteString == image)
        #expect(builder.itemImage(itemId: "1", type: type, index: 3, maxWidth: 9)?.absoluteString == image + "/3?maxWidth=9")
        #expect(builder.itemImage(itemId: "1", type: type, options: .init(imageIndex: 3))?.absoluteString
            == image + "?imageIndex=3")
        for index in [-1, Int.min] {
            #expect(builder.itemImage(itemId: "1", type: type, index: index) == nil)
            #expect(builder.itemImage(itemId: "1", type: type, options: .init(imageIndex: index)) == nil)
        }
    }

    @Test(arguments: zip(JellyfinImageURLBuilder.ImageFormat.allCases, ["Bmp", "Gif", "Jpg", "Png", "Webp", "Svg"]))
    func everyImageFormat(format: JellyfinImageURLBuilder.ImageFormat, name: String) {
        #expect(Builder.ImageFormat.allCases.count == 6)
        #expect(builder.itemImage(itemId: "1", options: .init(format: format))?.query() == "format=\(name)")
        #expect(builder.userImage(userId: "u", format: format)?.query() == "format=\(name)&userId=u")
    }

    @Test func allImageOptionsTogether() throws {
        let options = Builder.ImageOptions(
            maxWidth: 1, maxHeight: 2, width: 3, height: 4, quality: 5, fillWidth: 6, fillHeight: 7, tag: "a+b&c=d",
            format: .webp, percentPlayed: 33.3,
            unplayedCount: 8, blur: 9, backgroundColor: "#00a4dc", foregroundLayer: "é", imageIndex: 10,
        )
        let image = try #require(builder.itemImage(itemId: "1", type: .thumb, options: options))
        #expect(image.path == "/jf/Items/1/Images/Thumb")
        #expect(image.query(percentEncoded: true)?.split(separator: "&") == [
            "backgroundColor=%2300a4dc", "blur=9", "fillHeight=7", "fillWidth=6", "foregroundLayer=%C3%A9", "format=Webp",
            "height=4", "imageIndex=10", "maxHeight=2", "maxWidth=1", "percentPlayed=33.3", "quality=5", "tag=a%2Bb%26c%3Dd",
            "unplayedCount=8", "width=3",
        ])
        let blank = Builder.ImageOptions(tag: "", backgroundColor: " ", foregroundLayer: "")
        #expect(builder.itemImage(itemId: "1", options: blank)?.query() == nil)
    }

    /// The ID is a query value there, so nothing in it can change the endpoint.
    @Test(arguments: [("u", "u"), ("../Users", "../Users"), ("a/b", "a/b"), ("u&tag=x", "u%26tag%3Dx"), ("a+b", "a%2Bb")])
    func userImageHasOneEndpoint(userId: String, escaped: String) {
        #expect(builder.userImage(userId: userId)?.absoluteString == "https://a.example/jf/UserImage?userId=\(escaped)")
    }

    @Test(arguments: [
        ("http://nas", "ws://nas/socket"), ("https://a.example", "wss://a.example/socket"),
        ("HTTPS://a.example", "wss://a.example/socket"), ("http://[::1]:8096", "ws://[::1]:8096/socket"),
        ("http://192.168.1.2:8096/jellyfin", "ws://192.168.1.2:8096/jellyfin/socket"),
        ("https://a.example/a/b/", "wss://a.example/a/b/socket"), ("https://u:p@a.example/jf?x=1#y", "wss://a.example/jf/socket"),
    ])
    func webSocketURL(server: String, expected: String) {
        let socket = Builder.webSocketURL(baseURL: url(server), accessToken: "a+b&c", deviceId: "太")
        #expect(socket?.absoluteString == expected + "?ApiKey=a%2Bb%26c&deviceId=%E5%A4%AA")
    }

    @Test(arguments: [("", "d"), (" ", "d"), ("t", ""), ("t", "\n"), ("", "")])
    func webSocketNeedsTokenAndDevice(token: String, deviceId: String) {
        #expect(Builder.webSocketURL(baseURL: url("https://a.example"), accessToken: token, deviceId: deviceId) == nil)
    }
}
