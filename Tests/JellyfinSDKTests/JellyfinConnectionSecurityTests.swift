import Alamofire
import Foundation
@testable import JellyfinSDK
import JellyfinSDKTesting
import Network
import os
import Testing

private let publicInfo = #"{"Id":"server-1","ServerName":"Home"}"#
private let login = #"{"User":{"Id":"u1","Name":"alice"},"AccessToken":"new","ServerId":"server-1"}"#

private final class SentURLs: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: [String]())
    var values: [String] {
        storage.withLock { $0 }
    }

    func append(_ value: String) {
        storage.withLock { $0.append(value) }
    }
}

private func service(
    policy: JellyfinInsecureConnectionPolicy = .allowed,
    transport: any JellyfinTransport,
) -> JellyfinAuthService {
    JellyfinAuthService(
        client: JellyfinClient(metadata: TestMetadata(), transport: StubJellyfinTransport { _ in .status(500) }),
        store: JellyfinCredentialStore(secrets: InMemorySecretStore(), defaults: TestDefaults().defaults),
        insecureConnectionPolicy: policy,
        transport: transport,
    )
}

private func urls(_ transport: StubJellyfinTransport) -> [String] {
    transport.requests.compactMap { $0.url?.absoluteString }
}

struct JellyfinCertificateTests {
    /// An attacker who shows a bad certificate also answers over HTTP, and must not get the password that way.
    @Test(arguments: [-1201, -1202, -1203, -1204, -1205, -1206], ["192.168.1.2:8096", "nas", "https://nas:8096", "jf.example"])
    func aRefusedCertificateNeverLeadsToHTTP(code: Int, input: String) async throws {
        let transport = StubJellyfinTransport { request in
            guard request.url?.scheme == "http" else { throw URLError(URLError.Code(rawValue: code)) }
            return .json(request.httpMethod == "POST" ? login : publicInfo)
        }
        let service = service(transport: transport)
        await #expect(throws: JellyfinAPIError.untrustedCertificate) { try await service.discoverServer(rawInput: input) }
        let server = try #require(JellyfinServerURL.previewDestination(for: input))
        await #expect(throws: JellyfinAPIError.untrustedCertificate) {
            try await service.authenticate(serverURL: server, serverInfo: nil, username: "alice", password: "pw")
        }
        #expect(transport.requests.map { $0.url?.path } == ["/System/Info/Public", "/Users/AuthenticateByName"])
        #expect(transport.requests.allSatisfy { $0.url?.scheme == "https" })
    }

    /// `URLSession` reports some refused certificates as a general TLS failure.
    @Test(arguments: [
        ["NSErrorPeerCertificateChainKey": ["certificate"]], [NSURLErrorFailingURLPeerTrustErrorKey: "trust"],
        ["_kCFStreamErrorCodeKey": -9807], ["_kCFStreamErrorCodeKey": -9843],
    ] as [[String: any Sendable]])
    func aCertificateBehindAGeneralFailureNeverLeadsToHTTP(userInfo: [String: any Sendable]) async {
        let transport = StubJellyfinTransport { _ in throw URLError(.secureConnectionFailed, userInfo: userInfo) }
        await #expect(throws: JellyfinAPIError.untrustedCertificate) {
            try await service(transport: transport).discoverServer(rawInput: "nas:8096")
        }
        #expect(urls(transport) == ["https://nas:8096/System/Info/Public"])
    }

    /// What a port that only speaks HTTP answers to a TLS handshake.
    @Test func aPortWithoutTLSStillLeadsToHTTP() async throws {
        let transport = StubJellyfinTransport { request in
            guard request.url?.scheme == "http" else {
                throw URLError(.secureConnectionFailed, userInfo: ["_kCFStreamErrorCodeKey": -9836])
            }
            return .json(publicInfo)
        }
        let server = try await service(transport: transport).discoverServer(rawInput: "nas:8096")
        #expect(server.serverURL == url("http://nas:8096"))
    }

    @Test func aFailedServerTrustEvaluationIsACertificateProblem() {
        let error = AFError.serverTrustEvaluationFailed(reason: .noCertificatesFound)
        #expect(JellyfinAPIError(transport: error) == .untrustedCertificate)
        #expect(!JellyfinAPIError.untrustedCertificate.isConnectionFailure)
    }
}

struct JellyfinInsecureConnectionPolicyTests {
    @Test(arguments: [
        ("https://jf.example", [.allowed, .localNetworkOnly, .forbidden]), ("http://jf.example", [.allowed]),
        ("http://192.168.1.2:8096", [.allowed, .localNetworkOnly]), ("HTTP://nas", [.allowed, .localNetworkOnly]),
        ("http://[fe80::1]:8096", [.allowed, .localNetworkOnly]), ("ftp://nas", []),
    ] as [(String, Set<JellyfinInsecureConnectionPolicy>)])
    func permittedAddresses(address: String, expected: Set<JellyfinInsecureConnectionPolicy>) {
        #expect(Set(JellyfinInsecureConnectionPolicy.allCases.filter { $0.permits(url(address)) }) == expected)
    }

    @Test func forbiddenHTTPIsNeitherTypedNorFallenBackTo() async {
        let transport = StubJellyfinTransport { _ in throw URLError(.cannotConnectToHost) }
        let service = service(policy: .forbidden, transport: transport)
        await #expect(throws: JellyfinAPIError.insecureConnectionBlocked) {
            try await service.discoverServer(rawInput: "http://nas")
        }
        #expect(transport.requests.isEmpty)
        await #expect(throws: JellyfinAPIError.transportError(code: "NSURLErrorDomain#-1004")) {
            try await service.discoverServer(rawInput: "nas")
        }
        #expect(urls(transport) == ["https://nas/System/Info/Public"])
    }

    /// The caller may not have used discovery.
    @Test func credentialsAreNotSentWhereHTTPIsForbidden() async {
        let transport = StubJellyfinTransport { _ in .json(login) }
        let service = service(policy: .localNetworkOnly, transport: transport)
        let server = url("http://jf.example")
        await #expect(throws: JellyfinAPIError.insecureConnectionBlocked) {
            try await service.authenticate(serverURL: server, serverInfo: nil, username: "a", password: "b")
        }
        await #expect(throws: JellyfinAPIError.insecureConnectionBlocked) {
            try await service.initiateQuickConnect(serverURL: server)
        }
        await #expect(throws: JellyfinAPIError.insecureConnectionBlocked) {
            try await service.pollQuickConnect(.init(secret: "s", code: "1", serverURL: server), serverInfo: nil)
        }
        #expect(transport.requests.isEmpty)
    }
}

struct JellyfinBlockedConnectionTests {
    private static let prohibited = "unsatisfied (Local network prohibited), interface: en0[802.11], ipv4, uses wifi"

    private static func denial(code: Int, path: String) -> NSError {
        let cause = NSError(domain: "kCFErrorDomainCFNetwork", code: code, userInfo: ["_NSURLErrorNWPathKey": path])
        return NSError(domain: NSURLErrorDomain, code: code, userInfo: [NSUnderlyingErrorKey: cause])
    }

    /// App Transport Security stops the fallback, which is more useful to know than why HTTPS failed before it.
    @Test func blockedHTTPIsReported() async {
        let transport = StubJellyfinTransport {
            throw URLError($0.url?.scheme == "https" ? .secureConnectionFailed : .init(rawValue: -1022))
        }
        await #expect(throws: JellyfinAPIError.insecureConnectionBlocked) {
            try await service(transport: transport).discoverServer(rawInput: "nas")
        }
        #expect(transport.requests.count == 2)
    }

    @Test(arguments: [-1009, -1004, -1001])
    func aProhibitedPathIsALocalNetworkDenial(code: Int) async {
        let transport = StubJellyfinTransport { _ in throw Self.denial(code: code, path: Self.prohibited) }
        await #expect(throws: JellyfinAPIError.localNetworkDenied) {
            try await service(transport: transport).discoverServer(rawInput: "nas")
        }
        #expect(transport.requests.count == 1, "HTTP would be denied as well")
    }

    @Test func aRefusedNameLookupIsALocalNetworkDenial() {
        let lookup = NSError(domain: NSURLErrorDomain, code: -1003, userInfo: ["_kCFStreamErrorCodeKey": -65570])
        for error: any Error in [NWError.dns(-65570), lookup, AFError.sessionTaskFailed(error: lookup)] {
            #expect(JellyfinAPIError(transport: error) == .localNetworkDenied)
        }
    }

    @Test func otherFailuresAreNoDenial() {
        let offline = Self.denial(code: -1009, path: "unsatisfied (No network route)")
        #expect(JellyfinAPIError(transport: offline) == .networkUnavailable)
        #expect(JellyfinAPIError(transport: NWError.posix(.ENETDOWN)) != .localNetworkDenied)
        // Only the system's own description of the path counts, not what an address or a message contains.
        let named = NSError(domain: NSURLErrorDomain, code: -1004, userInfo: [NSLocalizedDescriptionKey: Self.prohibited])
        #expect(JellyfinAPIError(transport: named) == .transportError(code: "NSURLErrorDomain#-1004"))
    }
}

struct JellyfinHTTPSUpgradeTests {
    private static func moved(_ location: String, status: Int = 301) -> StubResponse {
        StubResponse(statusCode: status, headers: ["Location": location])
    }

    @Test(arguments: [301, 302, 307, 308], [
        ("https://nas/jf/System/Info/Public", "https://nas/jf"),
        ("https://NAS:8920/System/Info/Public", "https://nas:8920"),
        ("//nas/jf/System/Info/Public", nil), ("https://nas/", "https://nas/jf"),
    ] as [(String, String?)])
    func aServerThatMovedToHTTPSIsFollowed(status: Int, target: (location: String, server: String?)) async throws {
        let transport = StubJellyfinTransport {
            $0.url?.scheme == "https" ? .json(publicInfo) : Self.moved(target.location, status: status)
        }
        let service = service(transport: transport)
        guard let expected = target.server else {
            await #expect(throws: JellyfinAPIError.httpError(statusCode: status), "still HTTP") {
                try await service.discoverServer(rawInput: "http://nas/jf")
            }
            return
        }
        #expect(try await service.discoverServer(rawInput: "http://nas/jf").serverURL == url(expected))
        #expect(urls(transport) == [
            "http://nas/jf/System/Info/Public", expected + "/System/Info/Public", expected + "/QuickConnect/Enabled",
        ])
    }

    private static let refused = [
        "https://evil.example/System/Info/Public", "https://nas.evil.example/System/Info/Public",
        "https://nas@evil.example/System/Info/Public", "https://u:p@nas/System/Info/Public", "http://evil.example/",
        "https://nas/../System/Info/Public", "ftp://nas/System/Info/Public", "",
    ]

    /// Through a real `URLSession`, which follows redirects unless it is told not to.
    private func wire(_ handler: @escaping StubURLProtocol.Handler) -> (JellyfinAuthService, SentURLs) {
        let sent = SentURLs()
        let configuration = AlamofireJellyfinTransport.isolatedConfiguration()
        StubURLProtocol.install(in: configuration) {
            sent.append($0.url?.absoluteString ?? "")
            return try handler($0)
        }
        return (service(transport: AlamofireJellyfinTransport(configuration: configuration)), sent)
    }

    @Test(arguments: refused)
    func otherRedirectsAreRefused(location: String) async {
        let (service, sent) = wire { _ in Self.moved(location) }
        await #expect(throws: JellyfinAPIError.httpError(statusCode: 301)) {
            try await service.discoverServer(rawInput: "http://nas")
        }
        #expect(sent.values == ["http://nas/System/Info/Public"])
    }

    @Test func aDowngradeIsRefused() async {
        let (service, sent) = wire { _ in Self.moved("http://nas/System/Info/Public") }
        await #expect(throws: JellyfinAPIError.httpError(statusCode: 301)) {
            try await service.discoverServer(rawInput: "nas")
        }
        #expect(sent.values == ["https://nas/System/Info/Public"])
    }

    @Test func theUpgradeWorksThroughURLSessionButNotBackAgain() async throws {
        let (service, sent) = wire {
            $0.url?.scheme == "http" ? Self.moved("https://nas/System/Info/Public") : .json(publicInfo)
        }
        #expect(try await service.discoverServer(rawInput: "http://nas").serverURL == url("https://nas"))
        #expect(sent.values.count == 3)

        let (loop, loopSent) = wire {
            Self.moved(($0.url?.scheme == "http" ? "https" : "http") + "://nas/System/Info/Public")
        }
        await #expect(throws: JellyfinAPIError.httpError(statusCode: 301)) {
            try await loop.discoverServer(rawInput: "http://nas")
        }
        #expect(loopSent.values == ["http://nas/System/Info/Public", "https://nas/System/Info/Public"])
    }

    @Test func aBadCertificateAfterTheUpgradeIsReported() async {
        let (service, _) = wire {
            guard $0.url?.scheme == "http" else { throw URLError(.serverCertificateUntrusted) }
            return Self.moved("https://nas/System/Info/Public")
        }
        await #expect(throws: JellyfinAPIError.untrustedCertificate) {
            try await service.discoverServer(rawInput: "http://nas")
        }
    }
}
