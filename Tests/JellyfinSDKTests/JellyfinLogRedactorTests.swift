import Alamofire
import Foundation
@testable import JellyfinSDK
import Testing

struct JellyfinLogRedactorTests {
    /// Every text carries `SECRET` and/or `TAIL`. The whole output is pinned, so neither dropping the text nor eating what
    /// surrounds the value passes.
    static let vectors: [(text: String, expected: String)] = [
        // Authorization schemes, with and without the header name.
        ("Authorization: Bearer SECRET", "Authorization: REDACTED"),
        ("Authorization: Basic SECRET==", "Authorization: REDACTED"),
        ("authorization=bearer SECRET", "authorization=REDACTED"),
        (
            "Proxy-Authorization: Digest username=\"a\", response=\"SECRET\"",
            "Proxy-Authorization: REDACTED"
        ),
        (
            "Authorization: MediaBrowser Client=\"a b\", Token=\"SECRET\"",
            "Authorization: REDACTED"
        ),
        (
            "[\"Authorization\": \"Bearer SECRET\", \"Accept\": \"*/*\"]",
            "[\"Authorization\": REDACTED, \"Accept\": \"*/*\"]"
        ),
        (
            "Authorization = \"MediaBrowser Token=\\\"SECRET\\\", Client=\\\"TAIL\\\"\";",
            "Authorization = REDACTED;"
        ),
        ("Authorization%3A%20Bearer%20SECRET", "Authorization%3A%20REDACTED"),
        (
            "request with Bearer SECRET was refused",
            "request with Bearer REDACTED was refused"
        ),
        ("header=Basic%20SECRET", "header=Basic%20REDACTED"),
        // Matches both as a scheme and as a key; masking too much is fine.
        ("bearer token: SECRET", "bearer REDACTED REDACTED"),
        // Passwords with spaces and punctuation.
        ("Pw=\"SECRET with TAIL\"", "Pw=REDACTED"),
        ("Pw='SECRET with TAIL'", "Pw=REDACTED"),
        ("Pw=SECRET with TAIL", "Pw=REDACTED"),
        ("Password=true TAIL", "Password=REDACTED"),
        ("Password=false TAIL", "Password=REDACTED"),
        ("Password=null TAIL", "Password=REDACTED"),
        ("Password=REDACTED TAIL", "Password=REDACTED"),
        ("Password=<redacted> TAIL", "Password=REDACTED"),
        (
            "{\"Username\":\"a\",\"Pw\":\"SECRET \\\"quoted\\\" TAIL\"}",
            "{\"Username\":\"a\",\"Pw\":REDACTED}"
        ),
        (
            "{\"CurrentPw\":\"SECRET\",\"NewPw\":\"TAIL\"}",
            "{\"CurrentPw\":REDACTED,\"NewPw\":REDACTED}"
        ),
        ("Password: SECRET, with; TAIL}", "Password: REDACTED"),
        ("Password=\"SECRET TAIL", "Password=REDACTED"),
        ("?Pw=SECRET%20TAIL", "?Pw=REDACTED"),
        ("%26pw%3DSECRET%20TAIL", "%26pw%3DREDACTED"),
        ("%22Pw%22%3A%22SECRET%20TAIL%22", "%22Pw%22%3AREDACTED"),
        // Tokens.
        ("Token=\"SECRET\"", "Token=REDACTED"),
        ("Token=\"SECRET TAIL\"", "Token=REDACTED"),
        ("X-Emby-Token: SECRET", "X-Emby-Token: REDACTED"),
        ("token: Optional(\"SECRET\")", "token: Optional(REDACTED)"),
        (#"["Pw": Optional("SECRET"), "After": "END"]"#, #"["Pw": Optional(REDACTED), "After": "END"]"#),
        (#"["Authorization": Optional("Bearer SECRET")]"#, #"["Authorization": Optional(REDACTED)]"#),
        ("Pw=SECRET) TAIL", "Pw=REDACTED"),
        ("/socket?api_key=SECRET&deviceId=1", "/socket?api_key=REDACTED&deviceId=1"),
        ("GET /?%61pi_key=SECRET", "GET /?%61pi_key=REDACTED"),
        ("GET /?%61pi_key=SECRET&x=1", "GET /?%61pi_key=REDACTED&x=1"),
        ("GET /?%2561pi_key%3DSECRET", "GET /?%2561pi_key%3DREDACTED"),
        ("/a?%74oken=SECRET&x=1", "/a?%74oken=REDACTED&x=1"),
        ("/a?ApiKey%3DSECRET%26x%3D1", "/a?ApiKey%3DREDACTED"),
        ("/a?api%5Fkey%3DSECRET", "/a?api%5Fkey%3DREDACTED"),
        (
            "/a?url=http%253A%252F%252Fh%252Fs%253Fapi_key%253DSECRET",
            "/a?url=http%253A%252F%252Fh%252Fs%253Fapi_key%253DREDACTED"
        ),
        ("http%3A%2F%2Fuser%3ASECRET%40host%2Fpath", "http%3A%2F%2FREDACTED%40host%2Fpath"),
        // JSON nested inside a JSON string.
        (
            #"{"body":"{\"AccessToken\":\"SECRET TAIL\",\"Name\":\"a\"}"}"#,
            #"{"body":"{\"AccessToken\":REDACTED,\"Name\":\"a\"}"}"#
        ),
        (
            #"{"body":"{\"Pw\":\"SECRET \\\"q\\\" TAIL\",\"Name\":\"a\"}"}"#,
            #"{"body":"{\"Pw\":REDACTED,\"Name\":\"a\"}"}"#
        ),
        (
            #"{"body":"{\"Authorization\":\"Bearer SECRET\"}"}"#,
            #"{"body":"{\"Authorization\":REDACTED}"}"#
        ),
    ]

    @Test(arguments: vectors)
    func wholeCredentialIsMasked(text: String, expected: String) {
        let redacted = JellyfinLogRedactor.redactedText(text)
        #expect(redacted == expected)
        #expect(!redacted.contains("SECRET") && !redacted.contains("TAIL"))
        #expect(JellyfinLogRedactor.redactedText(redacted) == redacted, "not idempotent")
    }

    @Test(arguments: [
        "tcpwindow=65535 httpw: 3", "Creating OpenGL ES 2 view failed (0x3000)", "authorization failed",
        "http://h/a?name=a%20b",
    ])
    func harmlessTextIsKept(text: String) {
        #expect(JellyfinLogRedactor.redactedText(text) == text)
    }

    @Test func urlKeepsPathAndHarmlessItems() {
        let secret = url("https://user:pass@h.invalid:8096/jf/stream?api_key=s1&ApiKey=s2&X-Emby-Token=s3&Secret=s4"
            + "&MediaSourceId=abc&next=https%3A%2F%2Fh%2Fb%3Fapi_key%3DSECRET&NewPw=s5#token=s6")
        #expect(JellyfinLogRedactor.redactedURL(secret) == "https://h.invalid:8096/jf/stream?api_key=REDACTED"
            + "&ApiKey=REDACTED&X-Emby-Token=REDACTED&Secret=REDACTED&MediaSourceId=abc&next=REDACTED&NewPw=REDACTED")
    }

    /// A pattern that overflows its stack would return the text unmasked.
    @Test func longInputIsMasked() {
        let filler = String(repeating: #"a\"b token "#, count: 40000)
        for text in ["\"Pw\":\"\(filler)SECRET\"", "Token=\"\(filler)SECRET", "Password: \(filler)SECRET"] {
            #expect(!JellyfinLogRedactor.redactedText(text).contains("SECRET"))
        }
    }

    @Test func nestedErrorDescriptionsAreMasked() {
        let inner = NSError(domain: "Inner", code: 7, userInfo: [
            "headers": ["Authorization": "Bearer SECRET", "X-Emby-Token": "SECRET"], "Pw": "SECRET with SECRET",
        ])
        let outer = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [
            NSURLErrorFailingURLStringErrorKey: "https://u:SECRET@h/a?api_key=SECRET&x=1", NSUnderlyingErrorKey: inner,
        ])
        for text in [String(describing: outer), String(reflecting: outer), "\(outer.userInfo)", "\(inner.userInfo)"] {
            #expect(text.contains("SECRET"))
            #expect(!JellyfinLogRedactor.redactedText(text).contains("SECRET"))
        }
        #expect(JellyfinLogRedactor.errorKind(outer) == "NSURLErrorDomain#-1001")
    }

    @Test(arguments: [
        (#"{"date":"SECRET","map":{}}"#, "decoding.dataCorrupted"),
        (#"{"date":"2026-01-01T00:00:00Z","map":{"SECRET":"SECRET"}}"#, "decoding.typeMismatch"),
        (#"{"SECRET":1}"#, "decoding.keyNotFound"),
        (#"{"date":null,"map":{"SECRET":1}}"#, "decoding.valueNotFound"),
        ("SECRET", "decoding.dataCorrupted"),
    ])
    func errorKindNeverQuotesTheServer(body: String, expected: String) {
        struct Payload: Decodable {
            let date: Date
            let map: [String: Int]
        }
        #expect(throws: JellyfinAPIError.decodingError(kind: expected)) {
            try JellyfinJSON.decode(Payload.self, from: Data(body.utf8), statusCode: 200, emptyResponseCodes: [])
        }
    }

    @Test func errorKindNamesOnlyKnownDomains() {
        struct Custom: CustomNSError {
            static let errorDomain = "https://h/?api_key=SECRET"
            let errorCode = 9
        }
        for domain in [
            NSURLErrorDomain, NSPOSIXErrorDomain, NSCocoaErrorDomain, NSOSStatusErrorDomain, "kCFErrorDomainCFNetwork",
        ] {
            #expect(JellyfinLogRedactor.errorKind(NSError(domain: domain, code: -3)) == "\(domain)#-3")
        }
        let secret = NSError(domain: "token=SECRET", code: 42, userInfo: [NSLocalizedDescriptionKey: "SECRET"])
        #expect(JellyfinLogRedactor.errorKind(secret) == "OtherDomain#42")
        #expect(JellyfinLogRedactor.errorKind(Custom()) == "OtherDomain#9")
        #expect(JellyfinLogRedactor.errorKind(AFError.sessionTaskFailed(error: secret)) == "OtherDomain#42")
        #expect(JellyfinAPIError(transport: secret) == .transportError(code: "OtherDomain#42"))
    }

    @Test func errorKindOmitsDecodingKeysAndContext() {
        struct Key: CodingKey {
            var stringValue = "SECRET"
            var intValue: Int?
            init() {}
            init?(stringValue _: String) {}
            init?(intValue _: Int) {}
        }
        let context = DecodingError.Context(codingPath: [Key()], debugDescription: "SECRET")
        let kinds: [(DecodingError, String)] = [
            (.keyNotFound(Key(), context), "decoding.keyNotFound"),
            (.typeMismatch(Int.self, context), "decoding.typeMismatch"),
            (.valueNotFound(Int.self, context), "decoding.valueNotFound"),
            (.dataCorrupted(context), "decoding.dataCorrupted"),
        ]
        for (error, expected) in kinds {
            #expect(JellyfinLogRedactor.errorKind(error) == expected)
        }
    }

    @Test(arguments: [
        (JellyfinAPIError.transportError(code: "SECRET"), "transportError"),
        (.decodingError(kind: "SECRET"), "decodingError"), (.httpError(statusCode: 502), "httpError#502"),
        (.rateLimited(retryAfter: 5), "rateLimited"), (.unauthorized, "unauthorized"), (.timeout, "timeout"),
        (.serviceUnavailable(retryAfter: 5), "serviceUnavailable"), (.endpointObsolete, "endpointObsolete"),
        (.untrustedCertificate, "untrustedCertificate"), (.insecureConnectionBlocked, "insecureConnectionBlocked"),
        (.localNetworkDenied, "localNetworkDenied"),
        (.quickConnectDisabled, "quickConnectDisabled"), (.quickConnectExpired, "quickConnectExpired"),
    ])
    func errorKindOfAPIErrorsIsAFixedTag(error: JellyfinAPIError, expected: String) {
        #expect(JellyfinLogRedactor.errorKind(error) == expected)
    }

    @Test func credentialHoldersDescribeThemselvesWithoutSecrets() {
        let session = AuthenticatedSession(account: account("u"), accessToken: "SECRET")
        let quickConnect = QuickConnectSession(secret: "SECRET", code: "123456", serverURL: url("https://a.example"))
        let snapshot = JellyfinSessionSnapshot(serverURL: nil, userId: nil, accessToken: "SECRET", epoch: 1)
        for text in [
            "\(session)", String(reflecting: session), "\([session])", "\(quickConnect)", String(reflecting: quickConnect),
            "\(QuickConnectPollStatus.authenticated(session))", "\(snapshot)", String(reflecting: snapshot),
        ] {
            #expect(text.contains("<REDACTED>") && !text.contains("SECRET"), "\(text)")
        }
    }
}
