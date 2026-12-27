import Foundation
import JellyfinSDK
@testable import JellyfinSDKUI
import Testing

@MainActor
struct JellyfinAPIErrorTextTests {
    private static let contexts: [JellyfinLoginErrorText.Context] = [
        .discovery, .password, .quickConnect, .completion,
    ]

    @Test(arguments: [
        (JellyfinAPIError.serviceUnavailable(retryAfter: nil), "error.serviceUnavailable"),
        (.serviceUnavailable(retryAfter: 30), "error.serviceUnavailable"),
        (.endpointObsolete, "error.endpointObsolete"),
        (.forbidden, "error.forbidden"),
        (.untrustedCertificate, "error.untrustedCertificate"),
        (.insecureConnectionBlocked, "error.insecureConnectionBlocked"),
        (.localNetworkDenied, "error.localNetworkDenied"),
    ])
    func serverRejectionsUseTheCatalog(error: JellyfinAPIError, key: String) throws {
        let translations = try Catalog.translations(of: key)
        let english = try #require(translations["en"])
        let japanese = try #require(translations["ja"])
        #expect(!english.isEmpty)
        #expect(!japanese.isEmpty)
        #expect(japanese != english)

        // Command line builds do not compile the catalog, so the lookup may return the key.
        let looked = JellyfinStrings.string(String.LocalizationValue(key))
        #expect([key, english, japanese].contains(looked))
        for context in Self.contexts {
            #expect(JellyfinLoginErrorText.message(for: error, context: context) == looked)
        }
    }

    @Test func refusedCredentialsAreOnlyBlamedOnThePasswordForm() {
        for context in Self.contexts {
            let key: String.LocalizationValue = context == .password ? "error.credentials" : "error.unauthorized"
            let message = JellyfinLoginErrorText.message(for: JellyfinAPIError.unauthorized, context: context)
            #expect(message == JellyfinStrings.string(key))
        }
    }
}
