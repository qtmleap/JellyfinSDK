import Foundation
@testable import JellyfinSDK
import Testing

struct JellyfinServerURLTests {
    private func candidates(_ input: String) throws -> [String] {
        try JellyfinServerURL.candidateURLs(for: input).map(\.absoluteString)
    }

    @Test(arguments: [
        ("https://jf.example.com", "https://jf.example.com"),
        ("http://jf.example.com", "http://jf.example.com"),
        ("HTTPS://JF.Example.com:8920/", "https://jf.example.com:8920"),
        ("http://192.168.1.5:8096", "http://192.168.1.5:8096"),
        ("  https://jf.example.com/jellyfin/web/#/home?x=1 ", "https://jf.example.com/jellyfin"),
        ("https://jf.example.com/WEB/index.html?a=b", "https://jf.example.com"),
        ("https://web", "https://web"),
        ("https://jf.example.com/Jelly%20Fin/", "https://jf.example.com/Jelly%20Fin"),
        ("https://例え.jp", "https://xn--r8jz45g.jp"),
        ("http://[::1]:8096/", "http://[::1]:8096"),
    ])
    func explicitSchemeIsTheOnlyCandidate(input: String, expected: String) throws {
        #expect(try candidates(input) == [expected])
    }

    @Test(arguments: ["jf.example.com", "jf.example.com:443", "8.8.8.8", "134744072", "0x08.8.8.8", "example.local.com"])
    func publicHostIsNeverTriedUnencrypted(input: String) throws {
        let urls = try candidates(input)
        #expect(urls.count == 1)
        #expect(urls.first?.hasPrefix("https://") == true)
    }

    @Test(arguments: [
        "nas", "localhost", "nas.local", "nas.local.", "tv.lan", "tv.home", "x.home.arpa", "x.internal", "10.0.0.1",
        "127.0.0.1", "172.16.0.1", "172.31.255.1", "192.168.0.2:9000", "169.254.1.1", "100.64.0.1", "100.127.0.1",
        "[::1]", "[fe80::1]", "[fd00::1]:80", "[::ffff:192.168.0.1]", "localhost:8096", "192.168.1.10:8096",
    ])
    func localHostFallsBackToHTTP(input: String) throws {
        #expect(try candidates(input) == ["https://\(input)", "http://\(input)"])
    }

    /// Jellyfin's default port says nothing about where the host is.
    @Test(arguments: ["jf.example.com:8096", "8.8.8.8:8096", "[2001:db8::1]:8096"])
    func defaultPortDoesNotMakeAPublicHostLocal(input: String) throws {
        #expect(try candidates(input) == ["https://\(input)"])
    }

    @Test func pathIsKeptForBothSchemes() throws {
        #expect(try candidates("nas:8096/jf/web/") == ["https://nas:8096/jf", "http://nas:8096/jf"])
    }

    @Test(arguments: [
        "", "   ", "a b", "jf.example.com/a\tb", "https://", "://x", "ftp://x.com", "file:///etc", "javascript:alert(1)",
        "javascript:", "host:", "host:0", "host:65536", "host:abc", "https://user:pw@x.com", "user@x.com", "https://a..b",
        "https://-a.com", "https://a%2eb.com", "https://x.com/../y", "https://x.com/%2e%2e/y", "https://x.com/%252e%252e/y",
        "https://x.com/a%2fb", "https://x.com/a%5cb", "https://x.com/a\\b", "http:/host", "//host", "[::zz]", "https://...",
    ])
    func unusableInputIsRejected(input: String) {
        #expect(throws: JellyfinAPIError.invalidServerURL) { try JellyfinServerURL.candidateURLs(for: input) }
        #expect(JellyfinServerURL.previewDestination(for: input) == nil)
    }

    @Test func previewIsTheFirstCandidate() {
        #expect(JellyfinServerURL.previewDestination(for: "nas:8096")?.absoluteString == "https://nas:8096")
    }

    @Test func normalizedURLNeedsAScheme() throws {
        #expect(try JellyfinServerURL.normalizedURL(from: url("HTTP://Nas:8096/web/")).absoluteString == "http://nas:8096")
        #expect(throws: JellyfinAPIError.invalidServerURL) { try JellyfinServerURL.normalizedURL(from: url("nas/web")) }
    }

    @Test(arguments: [
        "172.15.0.1", "172.32.0.1", "100.63.0.1", "100.128.0.1", "192.169.0.1", "[2001:db8::1]", "[::ffff:8.8.8.8]",
        "notlocal", "a.b.c", "", ".", "1.1", "x.0x7f",
    ])
    func boundariesOfLocalNetworks(host: String) {
        #expect(JellyfinServerURL.isLocalOrPrivateHost(host) == (host == "notlocal"))
    }

    @Test func zoneOfAnIPv6AddressIsIgnored() {
        #expect(JellyfinServerURL.isLocalOrPrivateHost("fe80::1%en0"))
        #expect(!JellyfinServerURL.isLocalOrPrivateHost("2001:db8::1%en0"))
    }
}

struct ServerScopeTests {
    @Test func containsOnlyTheSameEndpoint() throws {
        let scope = try #require(ServerScope(url: url("https://a.example/jf/")))
        for inside in ["https://A.example:443/jf", "https://a.example/jf/Items?x=1"] {
            #expect(scope.contains(url(inside)), "\(inside)")
        }
        for outside in [
            "http://a.example/jf/Items", "https://b.example/jf", "https://a.example:444/jf", "https://a.example/jfx",
            "https://a.example/", "https://u:p@a.example/jf", "https://a.example/jf/../x", "https://a.example/jf/%2e%2e/x",
        ] {
            #expect(!scope.contains(url(outside)), "\(outside)")
        }
        #expect(!scope.contains(nil))
        #expect(ServerScope(url: url("ftp://a.example")) == nil)
    }

    @Test(arguments: [
        ("HTTPS://Example.COM:443/Jelly/", "https://example.com/Jelly"),
        ("http://example.com:80", "http://example.com"),
        ("http://example.com:8096/a%20b//", "http://example.com:8096/a%20b"),
        ("https://u:p@example.com/?q=1#f", "https://example.com"),
        // What KotatsuCore stores: see `ServerScope.connectionKey(for:)`.
        ("http://[::1]:8096", "http://[[::1]]:8096"),
    ])
    func connectionKeyIsCanonical(input: String, expected: String) {
        #expect(ServerScope.connectionKey(for: url(input)) == expected)
    }

    /// Tokens on users' devices are stored under these values. Computed with KotatsuCore, not with this package.
    @Test(arguments: [
        ("HTTPS://example.COM:443/", "05e5dc673912975ceebf78ff6e91990a799b3d1ca80bc3bd6c15c21572db27c5"),
        ("http://example.com:8096/JF//", "134a82f0d6644bbfb9c3b410b9ef4d731bdf0abc7504167bf762a2d91bbd8d49"),
        ("https://u:p@h.example/a%20b/?q=1#f", "7b7f1ccb1c36e1b06ad1c1bb2da12a8de62a1ee9ef3fd2624d49a385224e84ac"),
        ("http://192.168.1.2:8096", "dd216b94c9bf38457840b2271c86d5a609c537bd0c323d9f10102ed9c621529d"),
        ("http://[::1]:8096", "a7c12346cbb3c139e432989c6b486b6e36bc84c203f027ea06568b09b281974f"),
        ("https://xn--r8jz45g.jp", "266cf28e1f52cbee11a21325e02d6dee3be08adf97c0a6c6d5b0c9cb1ebe3f46"),
    ])
    func accountKeyNeverChanges(serverURL: String, expected: String) {
        #expect(JellyfinAccount.accountKey(serverURL: url(serverURL), userId: "User-1") == expected)
    }
}
