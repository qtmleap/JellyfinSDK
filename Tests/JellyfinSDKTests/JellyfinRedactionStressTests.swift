import Alamofire
import Foundation
@testable import JellyfinSDK
import Testing

/// Percent-encodes everything but letters and digits, `depth` times.
private func percentEncoded(_ text: String, depth: Int) -> String {
    (0 ..< depth).reduce(text) { partial, _ in
        partial.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? partial
    }
}

/// Escapes `text` like a JSON string inside a JSON string, `depth` times.
private func jsonEscaped(_ text: String, depth: Int) -> String {
    (0 ..< depth).reduce(text) { partial, _ in
        partial.replacingOccurrences(of: #"\"#, with: #"\\"#).replacingOccurrences(of: "\"", with: #"\""#)
    }
}

/// Every text carries `SECRET`, and `KEEP` where nothing justifies masking it.
struct JellyfinRedactionMatrixTests {
    static let tokenKeys = [
        "ApiKey", "api_key", "apikey", "API-KEY", "X-Emby-Token", "X-MediaBrowser-Token", "AccessToken", "access_token", "Secret",
    ]
    static let shortKeys = ["Pw", "NewPw", "CurrentPw"]
    static let passwordKeys = shortKeys + ["Password", "passwd"]
    static let authorizations = [
        #"MediaBrowser Client="TAIL app", Device="TV", DeviceId="d", Version="1", Token="SECRET""#,
        #"MediaBrowser Token="SECRET", Client="TAIL""#,
        #"Emby UserId="u", Token="SECRET""#,
        "Bearer SECRET", "bearer SECRET.TAIL-x_y~z+/==", "Basic U0VDUkVU.SECRET==",
    ]

    private func expectMasked(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let once = JellyfinLogRedactor.redactedText(text)
        let comment: Comment = "\(text)\n→ \(once)"
        #expect(!once.contains("SECRET") && !once.contains("TAIL"), comment, sourceLocation: sourceLocation)
        #expect(once.contains(JellyfinLogRedactor.mask), comment, sourceLocation: sourceLocation)
        #expect(once.contains("KEEP"), comment, sourceLocation: sourceLocation)
        #expect(JellyfinLogRedactor.redactedText(once) == once, "not idempotent", sourceLocation: sourceLocation)
    }

    // MARK: - Queries

    @Test(arguments: tokenKeys + passwordKeys, 0 ... 5)
    func queryItem(key: String, depth: Int) {
        for item in ["\(key)=SECRET", "\(key)=SECRET%2BTAIL%3D%3D", "\(key)=SECRET%20TAIL"] {
            let nested = percentEncoded("http://h.example/a?name=KEEP&\(item)", depth: depth)
            expectMasked("GET /b?next=\(nested) failed")
            expectMasked("/b?next=\(nested)")
            let redacted = JellyfinLogRedactor.redactedURL(url("https://h.example/KEEP?next=\(nested)&x=1"))
            #expect(!redacted.contains("SECRET") && !redacted.contains("TAIL"), "\(redacted)")
            #expect(redacted.contains("/KEEP?next="))
        }
    }

    @Test(arguments: tokenKeys)
    func itemsAroundATokenAreKept(key: String) {
        expectMasked("/a?x=1&\(key)=SECRET&name=KEEP")
        expectMasked("/a?\(key)=SECRET&\(key)=SECRET&name=KEEP")
        expectMasked("\(key): SECRET\nAccept: KEEP")
        let redacted = JellyfinLogRedactor.redactedURL(url("https://h.example/a?x=1&\(key)=SECRET&name=KEEP#\(key)=SECRET"))
        #expect(redacted == "https://h.example/a?x=1&\(key)=REDACTED&name=KEEP")
    }

    /// The name itself is encoded, once or twice.
    @Test(arguments: tokenKeys + passwordKeys, 1 ... 2)
    func encodedName(key: String, depth: Int) {
        let first = key.utf8.first.map { String(format: "%%%02X", $0) } ?? ""
        let name = percentEncoded(first, depth: depth - 1) + key.dropFirst()
        expectMasked("GET /a?name=KEEP&\(name)=SECRET")
        #expect(JellyfinLogRedactor.isSensitiveName(name))
        let redacted = JellyfinLogRedactor.redactedURL(url("https://h.example/a?name=KEEP&\(name)=SECRET"))
        #expect(!redacted.contains("SECRET") && redacted.contains("name=KEEP"))
    }

    /// An encoded name inside an encoded URL, behind and in front of other items.
    @Test(arguments: tokenKeys + passwordKeys, 0 ... 4)
    func encodedNameInANestedURL(key: String, depth: Int) {
        let first = key.utf8.first.map { String(format: "%%%02X", $0) } ?? ""
        for items in ["na%6De=KEEP&\(first)\(key.dropFirst())=SECRET", "a=KEEP&\(first)\(key.dropFirst())=SECRET&%78=1"] {
            expectMasked("/b?next=" + percentEncoded("http://h.example/a?\(items)", depth: depth))
        }
    }

    /// Decoding stops after 32 levels. What such a name says is unknown then, so it counts as a secret.
    @Test func deeplyEncodedNameFailsClosed() {
        func nested(_ depth: Int) -> String {
            "%" + String(repeating: "25", count: depth - 1) + "6Eame"
        }
        #expect(nested(1).removingPercentEncoding == "name")
        for depth in [1, 2, 31, 32] {
            #expect(!JellyfinLogRedactor.isSensitiveName(nested(depth)), "\(depth)")
        }
        // Not valid percent-encoding, so there is nothing left to decode.
        #expect(!JellyfinLogRedactor.isSensitiveName("100%") && !JellyfinLogRedactor.isSensitiveName("%256Eame%25"))
        for depth in [33, 34, 500, 50000] {
            let name = nested(depth)
            #expect(JellyfinLogRedactor.isSensitiveName(name), "\(depth)")
            expectMasked("GET /a?KEEP=1&\(name)=SECRET&x=KEEP")
            let text = JellyfinLogRedactor.redactedText("GET /a?\(name)=SECRET&x=KEEP")
            #expect(text == "GET /a?\(name)=REDACTED&x=KEEP")
            let redacted = JellyfinLogRedactor.redactedURL(url("https://h.example/a?\(name)=SECRET&x=KEEP"))
            #expect(redacted == "https://h.example/a?\(name)=REDACTED&x=KEEP")
        }
    }

    /// Decoding this one level at a time until nothing changes takes minutes. In a text, all of it may go.
    @Test(.timeLimit(.minutes(1))) func deeplyEncodedNameIsMaskedQuickly() {
        let name = "%" + String(repeating: "25", count: 500_000) + "6Eame"
        #expect(JellyfinLogRedactor.isSensitiveName(name))
        let once = JellyfinLogRedactor.redactedText("/a?\(name)=SECRET")
        #expect(!once.contains("SECRET") && once.contains(JellyfinLogRedactor.mask))
        #expect(JellyfinLogRedactor.redactedText(once) == once)
    }

    // MARK: - Headers

    @Test(arguments: authorizations, ["Authorization", "authorization", "X-Emby-Authorization", "Proxy-Authorization"])
    func authorizationHeader(value: String, name: String) {
        expectMasked("KEEP\n\(name): \(value)\nAccept: */*")
        expectMasked(#"KEEP ["\#(name)": "\#(jsonEscaped(value, depth: 1))"]"#)
        for depth in 0 ... 2 {
            expectMasked("KEEP " + jsonEscaped(#"{"\#(name)":"\#(jsonEscaped(value, depth: 1))"}"#, depth: depth))
        }
        for depth in 1 ... 3 {
            expectMasked("KEEP " + percentEncoded("\(name): \(value)", depth: depth))
        }
    }

    @Test(arguments: authorizations.filter { !$0.contains("TAIL app") && !$0.contains("Client") })
    func schemeWithoutHeaderName(value: String) {
        expectMasked("KEEP sent \(value)")
        expectMasked("KEEP sent " + jsonEscaped(value, depth: 1))
        for depth in 1 ... 3 {
            expectMasked("KEEP sent " + percentEncoded(value, depth: depth))
        }
    }

    // MARK: - User Info

    @Test(arguments: [
        "user:SECRET", "SECRET", "user:SECRET%40TAIL", "user:SECRET:TAIL", ":SECRET", "us%20er:SECRET!$TAIL",
        "user:SECRET%2FTAIL", "user:SECRET%3F%23%40TAIL%40",
    ], 0 ... 4)
    func userInfo(userInfo: String, depth: Int) {
        for scheme in ["http", "HTTPS", "wss"] {
            expectMasked("GET " + percentEncoded("\(scheme)://\(userInfo)@KEEP.example:8096/jf", depth: depth) + " failed")
        }
        let redacted = JellyfinLogRedactor.redactedURL(url("https://\(userInfo)@keep.example/a"))
        #expect(redacted == "https://keep.example/a")
    }

    @Test func anAtSignBehindTheAuthorityIsNotUserInfo() {
        for depth in 1 ... 3 {
            for path in ["/a", "?mail=a", "#a"] {
                let text = percentEncoded("http://KEEP.example\(path)@b", depth: depth)
                #expect(JellyfinLogRedactor.redactedText(text) == text)
            }
        }
        #expect(JellyfinLogRedactor.redactedText("http:%2F%2Fu:SECRET@TAIL@h%2Fa") == "http:%2F%2FREDACTED@h%2Fa")
    }

    // MARK: - JSON

    /// A JSON document as text inside another one, up to three levels deep, and that percent-encoded.
    @Test(arguments: tokenKeys + passwordKeys, 0 ... 3)
    func jsonValue(key: String, depth: Int) {
        for value in ["SECRET", "SECRET TAIL", "SECRET, TAIL}", #"SECRET\"TAIL"#, #"SECRET\\"#, #"SECRET \"q\" TAIL"#] {
            for colon in [":", " : "] {
                let json = #"{"Before":"KEEP","\#(key)"\#(colon)"\#(value)","After":"END"}"#
                let text = jsonEscaped(json, depth: depth)
                expectMasked(text)
                #expect(JellyfinLogRedactor.redactedText(text).contains("END"), "\(text)")
            }
        }
    }

    /// The same, percent-encoded on top: `depth` is how often, `nesting` how deep the JSON is.
    @Test(arguments: tokenKeys + passwordKeys, 1 ... 4)
    func encodedJSONValue(key: String, depth: Int) {
        for value in ["SECRET", "SECRET TAIL", "SECRET, TAIL}", #"SECRET\"TAIL"#, #"SECRET\\"#, #"SECRET \"q\" TAIL\\\""#] {
            let json = #"{"Before":"KEEP","\#(key)":"\#(value)","After":"END"}"#
            for nesting in 0 ... 2 {
                let text = percentEncoded(jsonEscaped(json, depth: nesting), depth: depth)
                expectMasked(text)
                #expect(JellyfinLogRedactor.redactedText(text).contains("END"), "\(text)")
            }
            expectMasked(percentEncoded(#"{"Before":"KEEP","\#(key)":"\#(value)"}"#, depth: depth))
        }
    }

    /// Only the value goes, whatever it ends with.
    @Test func whatFollowsAQuotedValueIsKept() {
        let vectors = [
            (#"{\"Token\":\"SECRET\\\\\",\"After\":\"END\"}"#, #"{\"Token\":REDACTED,\"After\":\"END\"}"#),
            ("%7B%22Pw%22%3A%22SECRET%5C%22TAIL%22%2C%22b%22%3A1%7D", "%7B%22Pw%22%3AREDACTED%2C%22b%22%3A1%7D"),
            ("%22Token%22%3A%22SECRET%5C%5C%22%7D", "%22Token%22%3AREDACTED%7D"),
            ("%255C%2522Pw%255C%2522%253A%255C%2522SECRET%255C%2522%257D", "%255C%2522Pw%255C%2522%253AREDACTED%257D"),
            // The value itself contains `%5C`, then an escaped quote.
            ("%22Pw%22%3A%22SECRET%255C%5C%22%7DTAIL%22%2C%22b%22%3A1", "%22Pw%22%3AREDACTED%2C%22b%22%3A1"),
            // A quote that does not end the value.
            ("Pw=\"SECRET\"TAIL", "Pw=REDACTED"),
            ("Pw=\"SECRET\nTAIL\" TAIL\nEND", "Pw=REDACTED\nEND"),
            ("Token='SECRET'TAIL END", "Token=REDACTED END"),
        ]
        for (text, expected) in vectors {
            #expect(JellyfinLogRedactor.redactedText(text) == expected)
            #expect(JellyfinLogRedactor.redactedText(expected) == expected)
        }
    }

    /// Text cut off in the middle of the value.
    @Test(arguments: tokenKeys + passwordKeys, 0 ... 3)
    func truncatedJSON(key: String, depth: Int) {
        expectMasked(jsonEscaped(#"{"Before":"KEEP","\#(key)":"SECRET TAIL"#, depth: depth))
        expectMasked(jsonEscaped(#"{"Before":"KEEP","\#(key)":"SECRET \"TAIL"#, depth: depth))
        expectMasked(percentEncoded(#"{"Before":"KEEP","\#(key)":"SECRET \"TAIL"#, depth: depth))
    }

    /// Either nothing is left to mask, or a pattern gave up and the whole text goes. Both are final.
    @Test func redactionEndsAtAFixedPointOrMasksEverything() {
        for key in ["token", "Pw"] {
            // More whitespace than the pattern has stack for.
            let text = "KEEP \(key)" + String(repeating: " ", count: 1_000_000) + "= SECRET"
            #expect(JellyfinLogRedactor.redactedText(text) == JellyfinLogRedactor.mask)
        }
        #expect(JellyfinLogRedactor.redactedText(JellyfinLogRedactor.mask) == JellyfinLogRedactor.mask)
        for unit in ["bearer token: ", "Pw=\"token=", "://a@token:", "?%61pi_key=x&token=", #"\"Pw\":\""#] {
            for count in [1, 9, 100] {
                let once = JellyfinLogRedactor.redactedText(String(repeating: unit, count: count) + "SECRET")
                #expect(!once.contains("SECRET") && once.contains(JellyfinLogRedactor.mask), "\(unit) \(count)")
                #expect(JellyfinLogRedactor.redactedText(once) == once, "\(unit) \(count)")
            }
        }
    }

    /// Running out of stack would leave the text unmasked.
    @Test(arguments: [#"a\"b "#, "%5C%22", "%2540", "%5C%5C", #"\"#, "%25", "&%61=1"])
    func longValue(filler: String) {
        let long = String(repeating: filler, count: 100_000)
        for text in [
            "Pw=\"\(long)SECRET\"",
            "%22Token%22%3A%22\(long)SECRET%22", "%2522Pw%2522%253A%2522\(long)SECRET", "Pw: \(long)SECRET",
        ] {
            #expect(!JellyfinLogRedactor.redactedText(text).contains("SECRET"))
        }
    }
}

// MARK: - Errors

struct JellyfinErrorRedactionStressTests {
    private struct Key: CodingKey {
        let stringValue: String
        let intValue: Int?

        init(stringValue: String) {
            self.stringValue = stringValue
            intValue = nil
        }

        init(intValue: Int) {
            stringValue = "SECRET"
            self.intValue = intValue
        }
    }

    private struct Leaky: LocalizedError, CustomStringConvertible, CustomNSError {
        static let errorDomain = "Bearer SECRET"
        let errorCode = -7
        let description = "SECRET"
        let errorDescription: String? = "api_key=SECRET"
        var errorUserInfo: [String: Any] {
            [NSLocalizedDescriptionKey: "SECRET"]
        }
    }

    private static let secrets = [
        "SECRET", "https://u:SECRET@h/a?api_key=SECRET", "Authorization: Bearer SECRET", #"{"AccessToken":"SECRET"}"#,
        "NSURLErrorDomain SECRET", "NSURLErrorDomain#-1001 Token=SECRET", "nsurlerrordomain.SECRET",
    ]

    /// A name from a fixed set and at most a number, never anything else.
    private func expectSafe(_ kind: String, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(kind.wholeMatch(of: /[A-Za-z.]+(#-?\d+)?/) != nil, "\(kind)", sourceLocation: sourceLocation)
        #expect(!kind.contains("SECRET"), "\(kind)", sourceLocation: sourceLocation)
    }

    @Test(arguments: secrets)
    func customDomainAndUserInfo(secret: String) {
        let userInfo: [String: Any] = [
            NSLocalizedDescriptionKey: secret, NSLocalizedFailureReasonErrorKey: secret, secret: secret,
            NSURLErrorFailingURLStringErrorKey: secret, NSUnderlyingErrorKey: NSError(domain: secret, code: 1),
            NSMultipleUnderlyingErrorsKey: [Leaky()], "headers": ["Authorization": secret],
        ]
        for code in [0, 401, -1001, Int.min, Int.max] {
            let custom = NSError(domain: secret, code: code, userInfo: userInfo)
            let known = NSError(domain: NSURLErrorDomain, code: code, userInfo: userInfo)
            #expect(JellyfinLogRedactor.errorKind(custom) == "OtherDomain#\(code)")
            #expect(JellyfinLogRedactor.errorKind(known) == "NSURLErrorDomain#\(code)")
            for error in [custom, known] {
                let failed = AFError.sessionTaskFailed(error: AFError.requestAdaptationFailed(error: error))
                #expect(JellyfinLogRedactor.errorKind(failed) == JellyfinLogRedactor.errorKind(error))
                // What is shown and logged of a failure that came from the system.
                for mapped in [JellyfinAPIError(transport: error), JellyfinAPIError(transport: failed)] {
                    expectSafe(JellyfinLogRedactor.errorKind(mapped))
                    for text in ["\(mapped)", String(reflecting: mapped), mapped.localizedDescription] {
                        #expect(!text.contains("SECRET"), "\(text)")
                    }
                }
            }
        }
        #expect(JellyfinLogRedactor.errorKind(Leaky()) == "OtherDomain#-7")
        #expect(!"\(JellyfinAPIError(transport: Leaky()))".contains("SECRET"))
    }

    @Test(arguments: secrets)
    func decodingErrors(secret: String) {
        let path: [any CodingKey] = [Key(stringValue: secret), Key(intValue: 3)]
        let context = DecodingError.Context(
            codingPath: path, debugDescription: secret, underlyingError: NSError(domain: secret, code: 1),
        )
        let errors: [(DecodingError, String)] = [
            (.keyNotFound(Key(stringValue: secret), context), "decoding.keyNotFound"),
            (.typeMismatch(String.self, context), "decoding.typeMismatch"),
            (.valueNotFound(String.self, context), "decoding.valueNotFound"),
            (.dataCorrupted(context), "decoding.dataCorrupted"),
        ]
        for (error, expected) in errors {
            #expect(JellyfinLogRedactor.errorKind(error) == expected)
            let wrapped = AFError.responseSerializationFailed(reason: .decodingFailed(error: error))
            #expect(JellyfinLogRedactor.errorKind(wrapped) == expected)
            #expect(JellyfinAPIError(transport: error) == .transportError(code: expected))
        }
    }

    /// Dictionary keys and values of an answer that cannot be decoded.
    @Test func decodingFailureNeverQuotesTheAnswer() {
        let bodies = [
            #"{"SECRET":"SECRET"}"#, #"{"a":{"SECRET":null}}"#, #"["SECRET"]"#, "SECRET", #"{"AccessToken":"SECRET"#, "",
        ]
        for body in bodies {
            do {
                _ = try JellyfinJSON.decode(
                    [String: [String: Int]].self, from: Data(body.utf8), statusCode: 200, emptyResponseCodes: [],
                )
                Issue.record("decoded \(body)")
            } catch {
                for text in ["\(error)", String(reflecting: error), error.localizedDescription] {
                    #expect(!text.contains("SECRET"), "\(text)")
                }
                expectSafe(JellyfinLogRedactor.errorKind(error))
            }
        }
    }

    /// Anyone can create these with any text, so the text is left out.
    @Test(arguments: secrets)
    func apiErrorsWithForeignText(secret: String) {
        let errors: [(JellyfinAPIError, String)] = [
            (.transportError(code: secret), "transportError"), (.decodingError(kind: secret), "decodingError"),
        ]
        for (error, expected) in errors {
            #expect(JellyfinLogRedactor.errorKind(error) == expected)
            #expect(JellyfinLogRedactor.errorKind(AFError.sessionTaskFailed(error: error)) == expected)
        }
    }
}
