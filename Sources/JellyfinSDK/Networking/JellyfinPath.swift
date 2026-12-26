import Foundation

/// Builds endpoint paths from IDs. The results are percent-encoded, as `JellyfinRequestType.path` requires.
public enum JellyfinPath {
    /// Escapes one ID as a single path segment. Do not escape the result again.
    ///
    /// Rejects anything that could address another endpoint: empty IDs, dot segments and separators, percent-encoded ones
    /// included.
    /// - Throws: `JellyfinRequestError.invalidPathSegment`
    public static func segment(_ raw: String) throws -> String {
        guard !raw.isEmpty, !raw.contains("/"), ServerScope.isSafePath(raw),
              let escaped = raw.addingPercentEncoding(withAllowedCharacters: segmentCharacters)
        else { throw JellyfinRequestError.invalidPathSegment }
        return escaped
    }

    /// Joins raw segments: `build("Users", userId, "Items")` is `/Users/<userId>/Items`.
    /// - Throws: `JellyfinRequestError.invalidPathSegment`
    public static func build(_ segments: String...) throws -> String {
        try segments.map { try "/" + segment($0) }.joined()
    }

    /// Checks a percent-encoded path before it becomes part of a URL. Adds a missing leading slash.
    static func validated(_ path: String) throws -> String {
        let absolute = path.hasPrefix("/") ? path : "/" + path
        let segments = absolute.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        guard ServerScope.isSafePath(absolute), segments.allSatisfy({ !$0.isEmpty && isEncoded($0) }) else {
            throw JellyfinRequestError.invalidPath
        }
        return absolute
    }

    /// Whether `segment` consists of allowed characters and complete percent escapes only.
    private static func isEncoded(_ segment: Substring) -> Bool {
        let parts = segment.split(separator: "%", omittingEmptySubsequences: false)
        return parts.dropFirst().allSatisfy { $0.count >= 2 && $0.prefix(2).allSatisfy { $0.isASCII && $0.isHexDigit } }
            && parts.allSatisfy { $0.unicodeScalars.allSatisfy(segmentCharacters.contains) }
    }

    private static let segmentCharacters = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%;"))
}
