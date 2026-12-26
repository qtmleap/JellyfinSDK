import Foundation
import JellyfinSDK
@testable import JellyfinSDKUI
import Testing

@MainActor
struct JellyfinStorageErrorTextTests {
    private static let catalogURL = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "Sources/JellyfinSDKUI/Resources/Localizable.xcstrings")

    /// The catalog's translations of `key`, by language.
    private func translations(of key: String) throws -> [String: String] {
        let data = try Data(contentsOf: Self.catalogURL)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        let localizations = try #require(strings[key]?["localizations"] as? [String: [String: Any]])
        return localizations.compactMapValues { ($0["stringUnit"] as? [String: String])?["value"] }
    }

    @Test(arguments: [
        (JellyfinStorageError.credentialsNotSaved, "error.storage.notSaved"),
        (.credentialsNotErased, "error.storage.notErased"),
        (.accountNotFound, "error.storage.accountNotFound"),
        (.ambiguousUserId, "error.storage.accountNotFound"),
    ])
    func storageErrorsUseTheCatalog(error: JellyfinStorageError, key: String) throws {
        let translations = try translations(of: key)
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
