import Alamofire
import Foundation

/// Removes credentials from text before it is logged. Masks too much rather than too little.
public enum JellyfinLogRedactor {
    public static let mask = "REDACTED"

    // MARK: - Names

    /// Names are compared in lowercase and without `_` / `-`, so `api_key`, `ApiKey` and `X-Emby-Token` all match.
    private static let sensitiveNameFragments = ["apikey", "token", "secret", "password", "passwd", "authorization"]
    /// Too short to match as a fragment (`tcpwindow`).
    private static let sensitiveExactNames: Set<String> = ["pw", "currentpw", "newpw"]

    /// Whether a query item, header or JSON key of this name holds a credential.
    public static func isSensitiveName(_ name: String) -> Bool {
        var decoded = name
        for _ in 0 ..< 3 {
            guard let next = decoded.removingPercentEncoding, next != decoded else { break }
            decoded = next
        }
        let key = decoded.lowercased().filter { $0 != "_" && $0 != "-" }
        return sensitiveExactNames.contains(key) || sensitiveNameFragments.contains { key.contains($0) }
    }

    // MARK: - Patterns

    /// A percent sign, however many times it was itself percent-encoded.
    private static let percent = "%(?:25)*"
    private static let space = #"(?:\s|\#(percent)20)*"#
    /// Optional closing quote of the key, then `=` / `:`, plain or encoded.
    private static let separator =
        #"(?:\\*["']|\#(percent)2[27])?\#(space)(?:[=:]+>?|\#(percent)3[AD])\#(space)"#
            + #"(?:Optional\()?"#

    /// Already masked: stop there only at a structural boundary, so redacting twice keeps the rest while
    /// `Password=REDACTED tail` still masks `tail`.
    private static let masked = "(?:REDACTED|<redacted>)"
    private static let lineBoundary = #"(?=$|[\r\n,}\]]|;(?=$|[\r\n]))"#
    private static let tokenBoundary = #"(?=$|[\r\n,&\s"'<>}\])])"#

    /// Quoted values, spaces included. An unterminated quote (truncated text) runs to the end. The first form is JSON
    /// nested in a JSON string, closed by a quote with as many backslashes as the opening one.
    private static let quotedValue =
        #"(\\+)"(?:[\s\S]*?(?<!\\)\2"|[\s\S]*)"#
            + #"|"[^"\\]*+(?:\\[\s\S][^"\\]*+)*+"?"#
            + #"|'[^'\\]*+(?:\\[\s\S][^'\\]*+)*+'?"#
            + #"|\#(percent)22[^\r\n]*?\#(percent)22"#

    /// Credentials that may contain spaces and punctuation. Where an unquoted one ends is unknowable, so the rest of the
    /// line goes with it.
    private static let lineValuePattern =
        #"(?i)((?:(?:authorization|password|passwd)[\w-]*+"#
            + #"|(?:(?<![A-Za-z0-9])|(?<=%[0-9A-F]{2}))(?:current|new)?pw)\#(separator))"#
            + #"(?:\#(masked)\#(lineBoundary)|\#(quotedValue)|(?:true|false|null)\#(lineBoundary)|[^\r\n]+)"#

    /// Opaque keys, which never contain whitespace.
    private static let tokenValuePattern =
        #"(?i)((?:api(?:[_-]|\#(percent)5F|\#(percent)2D)?key|token|secret)[\w-]*+\#(separator))"#
            + #"(?:\#(masked)\#(tokenBoundary)|\#(quotedValue)|[^&\s"'<>]+)"#

    /// `Bearer x` / `Basic x` without the header name in front of it.
    private static let schemePattern =
        #"(?i)((?<![A-Za-z])(?:bearer|basic)(?:\s|\+|\#(percent)20)+)[^\s"'&<>]+"#

    private static let userInfoPattern = #"(://)[^/\s"'?#]+@"#
    private static let encodedUserInfoPattern =
        #"(?i)(\#(percent)3A(?:\#(percent)2F){2})(?:(?!\#(percent)2F)[^\s"'&/])*?\#(percent)40"#

    /// Query parameters whose names contain percent-encoding (`?%61pi_key=…`).
    private static let encodedQueryItem = try? NSRegularExpression(
        pattern: #"(?i)([?&]|\#(percent)3F|\#(percent)26)([^=&\s"'<>#]*%[0-9A-F]{2}[^=&\s"'<>#]*)"#
            + #"(=|\#(percent)3D)([^&\s"'<>#]+)"#,
    )

    // MARK: - Redaction

    /// The URL without credentials, fragment and secret query values. The path and harmless query items are kept.
    public static func redactedURL(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            return "<unparseable-url>"
        }
        components.user = nil
        components.password = nil
        components.fragment = nil
        components.percentEncodedQueryItems = components.percentEncodedQueryItems?.map { item in
            // A harmless name can still carry a whole URL with its own key.
            let isNested = item.value.map { redactedText($0) != $0 } ?? false
            return isNested || isSensitiveName(item.name) ? URLQueryItem(name: item.name, value: mask) : item
        }
        return components.string ?? "<unparseable-url>"
    }

    /// Masks secrets inside text that comes from elsewhere. Redact before truncating; safe to apply twice.
    public static func redactedText(_ text: String) -> String {
        [
            (userInfoPattern, "$1\(mask)@"),
            (encodedUserInfoPattern, "$1\(mask)%40"),
            (lineValuePattern, "$1\(mask)"),
            (tokenValuePattern, "$1\(mask)"),
            (schemePattern, "$1\(mask)"),
        ].reduce(redactingEncodedQueryItems(in: text)) { partial, rule in
            partial.replacingOccurrences(of: rule.0, with: rule.1, options: .regularExpression)
        }
    }

    private static func redactingEncodedQueryItems(in text: String) -> String {
        guard text.contains("%"), let encodedQueryItem else { return text }
        let result = NSMutableString(string: text)
        let range = NSRange(location: 0, length: result.length)
        for match in encodedQueryItem.matches(in: text, range: range).reversed() {
            guard isSensitiveName(result.substring(with: match.range(at: 2))) else { continue }
            result.replaceCharacters(in: match.range(at: 4), with: mask)
        }
        return result as String
    }

    // MARK: - Errors

    /// Error domains the system defines. Any other domain is arbitrary text.
    private static let knownDomains: Set<String> = [
        NSURLErrorDomain, NSPOSIXErrorDomain, NSCocoaErrorDomain, NSOSStatusErrorDomain, "kCFErrorDomainCFNetwork",
    ]

    /// What went wrong, as one of a fixed set of names plus at most a number. Never text from the error itself, which can
    /// embed parts of the response, URLs or header values.
    public static func errorKind(_ error: any Error) -> String {
        if let error = error as? JellyfinAPIError { return apiKind(error) }
        if let error = error as? DecodingError { return decodingKind(error) }
        if let underlying = error.asAFError?.underlyingError { return errorKind(underlying) }
        let bridged = error as NSError
        return "\(knownDomains.contains(bridged.domain) ? bridged.domain : "OtherDomain")#\(bridged.code)"
    }

    /// Leaves out the texts in `transportError` and `decodingError`: anyone can create those with any content.
    private static func apiKind(_ error: JellyfinAPIError) -> String {
        switch error {
            case .invalidServerURL: "invalidServerURL"
            case .unauthorized: "unauthorized"
            case .forbidden: "forbidden"
            case .notFound: "notFound"
            case .rateLimited: "rateLimited"
            case let .httpError(statusCode): "httpError#\(statusCode)"
            case .serviceUnavailable: "serviceUnavailable"
            case .endpointObsolete: "endpointObsolete"
            default: transportKind(error)
        }
    }

    private static func transportKind(_ error: JellyfinAPIError) -> String {
        switch error {
            case .quickConnectDisabled: "quickConnectDisabled"
            case .quickConnectExpired: "quickConnectExpired"
            case .networkUnavailable: "networkUnavailable"
            case .timeout: "timeout"
            case .sslError: "sslError"
            case .transportError: "transportError"
            case .decodingError: "decodingError"
            case .cancelled: "cancelled"
            default: "other"
        }
    }

    /// Leaves out keys and coding paths, because dictionary keys come from the server.
    private static func decodingKind(_ error: DecodingError) -> String {
        switch error {
            case .keyNotFound: "decoding.keyNotFound"
            case .typeMismatch: "decoding.typeMismatch"
            case .valueNotFound: "decoding.valueNotFound"
            case .dataCorrupted: "decoding.dataCorrupted"
            @unknown default: "decoding.unknown"
        }
    }
}
