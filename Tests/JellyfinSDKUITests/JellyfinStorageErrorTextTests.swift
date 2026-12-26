import Foundation
import JellyfinSDK
@testable import JellyfinSDKUI
import Testing

@MainActor
struct JellyfinStorageErrorTextTests {
    @Test(arguments: [
        (JellyfinStorageError.credentialsNotSaved, "error.storage.notSaved"),
        (.credentialsNotErased, "error.storage.notErased"),
        (.accountNotFound, "error.storage.accountNotFound"),
        (.ambiguousUserId, "error.storage.accountNotFound"),
    ])
    func storageErrorsUseTheCatalog(error: JellyfinStorageError, key: String) throws {
        let translations = try Catalog.translations(of: key)
        let english = try #require(translations["en"])
        let japanese = try #require(translations["ja"])
        #expect(!english.isEmpty)
        #expect(!japanese.isEmpty)
        #expect(japanese != english)

        // Command line builds do not compile the catalog, so the lookup may return the key.
        let looked = JellyfinStrings.string(String.LocalizationValue(key))
        #expect([key, english, japanese].contains(looked))
        #expect(JellyfinLoginErrorText.message(for: error, context: .completion) == looked)
        #expect(JellyfinLoginErrorText.message(for: error, context: .quickConnect) == looked)
    }

    @Test func aStorageFailureFromTheHostIsShownLocalized() async {
        let harness = Harness()
        harness.host.error = JellyfinStorageError.credentialsNotSaved
        await harness.connect()
        harness.model.username = "alice"
        await harness.model.signIn()?.value

        #expect(harness.model.errorMessage == JellyfinStrings.string("error.storage.notSaved"))
    }
}
