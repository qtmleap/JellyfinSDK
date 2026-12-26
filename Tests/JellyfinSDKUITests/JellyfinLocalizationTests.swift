import Foundation
import Testing

struct JellyfinLocalizationTests {
    private static let sources = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "Sources/JellyfinSDKUI")

    private func catalog() throws -> [String: [String: Any]] {
        let data = try Data(contentsOf: Self.sources.appending(path: "Resources/Localizable.xcstrings"))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(root["strings"] as? [String: [String: Any]])
    }

    /// Keys passed to `JellyfinStrings.string`, with interpolations written the way the catalog stores them.
    private func usedKeys() throws -> Set<String> {
        let enumerator = try #require(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
        let call = /JellyfinStrings\.string\(\s*"((?:[^"\\]|\\\((?:[^()]|\([^()]*\))*\))*)"/
        let interpolation = /\\\((?:[^()]|\([^()]*\))*\)/
        var keys: Set<String> = []
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in text.matches(of: call) {
                keys.insert(String(match.1).replacing(interpolation, with: "%@"))
            }
        }
        return keys
    }

    @Test func catalogIsValidJSON() throws {
        let data = try Data(contentsOf: Self.sources.appending(path: "Resources/Localizable.xcstrings"))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["sourceLanguage"] as? String == "en")
        #expect(root["strings"] is [String: Any])
    }

    @Test func everyKeyIsTranslatedIntoEnglishAndJapanese() throws {
        for (key, entry) in try catalog() {
            let localizations = try #require(entry["localizations"] as? [String: [String: Any]])
            for language in ["en", "ja"] {
                let unit = localizations[language]?["stringUnit"] as? [String: String]
                #expect(unit?["state"] == "translated", "\(key) lacks \(language)")
                #expect(unit?["value"]?.isEmpty == false, "\(key) is empty in \(language)")
            }
        }
    }

    @Test func catalogMatchesTheKeysUsedInSource() throws {
        let used = try usedKeys()
        let defined = try Set(catalog().keys)
        #expect(used.subtracting(defined).isEmpty, "Missing from catalog: \(used.subtracting(defined))")
        #expect(defined.subtracting(used).isEmpty, "Unused in source: \(defined.subtracting(used))")
    }
}
