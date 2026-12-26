import Foundation
import Testing

/// Reads the source catalog, which command line builds do not compile.
enum Catalog {
    static let url = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "Sources/JellyfinSDKUI/Resources/Localizable.xcstrings")

    /// The translations of `key`, by language.
    static func translations(of key: String) throws -> [String: String] {
        let data = try Data(contentsOf: url)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        let localizations = try #require(strings[key]?["localizations"] as? [String: [String: Any]])
        return localizations.compactMapValues { ($0["stringUnit"] as? [String: String])?["value"] }
    }
}
