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
    ///
    /// A name that is still percent-encoded after 32 passes counts as one: it is no real name, and decoding it to the end
    /// would take time quadratic in its length.
    public static func isSensitiveName(_ name: String) -> Bool {
        var decoded = name
        for _ in 0 ..< 32 {
            guard let next = decoded.removingPercentEncoding, next != decoded else { break }
            decoded = next
        }
        if let next = decoded.removingPercentEncoding, next != decoded { return true }
        let key = decoded.lowercased().filter { $0 != "_" && $0 != "-" }
        return sensitiveExactNames.contains(key) || sensitiveNameFragments.contains { key.contains($0) }
    }

    // MARK: - Patterns

    /// A percent sign, however many times it was itself percent-encoded.
    private static let percent = "%(?:25)*"
    private static let space = #"(?:\s|\#(percent)20)*"#
    /// Optional closing quote of the key, then `=` / `:`, plain or encoded.
    private static let separator =
        #"(?:(?:\\|\#(percent)5C)*(?:["']|\#(percent)2[27]))?\#(space)(?:[=:]+>?|\#(percent)3[AD])\#(space)"#
            + #"(?:Optional\()?"#

    /// Already masked: stop there only at a structural boundary, so redacting twice keeps the rest while
    /// `Password=REDACTED tail` still masks `tail`.
    private static let masked = "(?:REDACTED|<redacted>)"
    /// `,`, `}` and `]`, percent-encoded.
    private static let encodedBoundary = "\(percent)(?:2C|7D|5D)"
    private static let lineBoundary = #"(?=$|[\r\n,}\])]|;(?=$|[\r\n])|\#(encodedBoundary))"#
    private static let tokenBoundary = #"(?=$|[\r\n,&\s"'<>}\])]|\#(encodedBoundary))"#

    /// Quoted values, spaces included, plain or percent-encoded. An unterminated quote (truncated text) runs to the end.
    ///
    /// JSON nested in a JSON string opens with n backslashes before the quote. There, a backslash inside the value is
    /// written as n + 1 of them, so the quote that closes it follows an even number of those and then the same n. With any
    /// other number it is part of the value. For plain JSON, n is 0.
    ///
    /// The lazy loops are deliberate: a repeated group keeps state per repetition and can run out of stack on a long value,
    /// which costs the whole text (see `matches`).
    ///
    /// Percent-encoded, only a backslash encoded as often as the quote counts; `%5C` in the value itself is one level deeper.
    ///
    /// Captures groups 2 to 6, so it has to follow exactly one group.
    private static let quotedValue =
        #"(?:(\\*+)(["'])(?:[\s\S]*?(?<!\\)(?:(?:\2\\){2})*+\2\3|[\s\S]*)"#
            + #"|((?:\#(percent)5C)*+)(%((?:25)*+)2[27])"#
            + #"(?:[^\r\n]*?(?<!%(?:25){0,32}5C)(?:(?:\4%(?:\6)5C){2})*+\4\5|[^\r\n]*))"#

    /// Credentials that may contain spaces and punctuation. Where an unquoted one ends is unknowable, so the rest of the
    /// line goes with it, as does whatever follows a closing quote that does not end the value.
    private static let lineValuePattern =
        #"(?i)((?:(?:authorization|password|passwd)[\w-]*+"#
            + #"|(?:(?<![A-Za-z0-9])|\#(percent)[0-9A-F]{2})(?:current|new)?pw)\#(separator))"#
            + #"(?:\#(masked)\#(lineBoundary)|\#(quotedValue)(?:\#(lineBoundary)|[^\r\n]*)"#
            + #"|(?:true|false|null)\#(lineBoundary)|[^\r\n]+)"#

    /// Opaque keys, which never contain whitespace.
    private static let tokenValuePattern =
        #"(?i)((?:api(?:[_-]|\#(percent)5F|\#(percent)2D)?key|token|secret)[\w-]*+\#(separator))"#
            + #"(?:\#(masked)\#(tokenBoundary)|\#(quotedValue)(?:\#(tokenBoundary)|[^&\s"'<>]*)|[^&\s"'<>]+)"#

    /// `Bearer x` / `Basic x` without the header name in front of it.
    private static let schemePattern =
        #"(?i)((?<![A-Za-z])(?:bearer|basic)(?:\s|\+|\#(percent)20)+)[^\s"'&<>]+"#

    private static let userInfoPattern = #"(://)[^/\s"'?#]+@"#
    /// Up to the last `@` of the authority, which ends at a delimiter encoded as often as the slashes before it. One that was
    /// encoded more often is part of the password.
    private static let encodedUserInfoPattern =
        #"(?i)((?::|\#(percent)3A)%((?:25)*+)2F%(?:\2)2F)"#
            + #"(?:(?!%(?:\2)(?:2F|3F|23))[^\s"'&/?#]){0,20000}(@|\#(percent)40)"#

    /// The names of query parameters that contain percent-encoding (`?%61pi_key=…`), up to the value.
    private static let encodedQueryName = try? NSRegularExpression(
        pattern: #"(?i)(?:[?&]|\#(percent)3F|\#(percent)26)"#
            + #"([^%=&?\s"'<>#]*+(?:%(?!(?:25)*(?:3D|3F|26))[^%=&?\s"'<>#]*+){1,64}+)(?:=|\#(percent)3D)"#,
    )

    private static let rules: [(regex: NSRegularExpression?, template: String)] = [
        (userInfoPattern, "$1\(mask)@"),
        (encodedUserInfoPattern, "$1\(mask)$3"),
        (lineValuePattern, "$1\(mask)"),
        (tokenValuePattern, "$1\(mask)"),
        (schemePattern, "$1\(mask)"),
    ].map { (try? NSRegularExpression(pattern: $0.0), $0.1) }

    private static let queryValueEnd = CharacterSet(charactersIn: "&\"'<>#").union(.whitespacesAndNewlines)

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

    /// Masks secrets inside text that comes from elsewhere. Redact before truncating; applying it twice changes nothing.
    public static func redactedText(_ text: String) -> String {
        var current = text
        // One pass is normally enough. Where a mask exposes something new to another rule, repeat until nothing changes.
        for _ in 0 ..< 8 {
            guard let next = redactingOnce(current) else { return mask }
            if next == current { return current }
            current = next
        }
        return mask
    }

    /// `nil` if a pattern failed.
    private static func redactingOnce(_ text: String) -> String? {
        rules.reduce(redactingEncodedQueryItems(in: text)) { partial, rule in
            guard let partial, let regex = rule.regex, let found = matches(of: regex, in: partial) else { return nil }
            let source = partial as NSString
            var result = ""
            var copied = 0
            for match in found {
                result += source.substring(with: NSRange(location: copied, length: match.range.location - copied))
                result += regex.replacementString(for: match, in: partial, offset: 0, template: rule.template)
                copied = NSMaxRange(match.range)
            }
            return found.isEmpty ? partial : result + source.substring(from: copied)
        }
    }

    /// `nil` if the search was aborted, for example because it ran out of stack. The usual functions report that as
    /// "no match", which would let the text through unmasked.
    private static func matches(of regex: NSRegularExpression, in text: String) -> [NSTextCheckingResult]? {
        var found: [NSTextCheckingResult] = []
        var isComplete = false
        let range = NSRange(location: 0, length: (text as NSString).length)
        regex.enumerateMatches(in: text, options: .reportCompletion, range: range) { match, flags, _ in
            if let match { found.append(match) }
            if flags.contains(.completed) { isComplete = !flags.contains(.internalError) }
        }
        return isComplete ? found : nil
    }

    private static func redactingEncodedQueryItems(in text: String) -> String? {
        guard text.contains("%") else { return text }
        guard let encodedQueryName, let found = matches(of: encodedQueryName, in: text) else { return nil }
        let source = text as NSString
        var result = ""
        var copied = 0
        for match in found {
            let start = NSMaxRange(match.range)
            guard match.range.location >= copied, isSensitiveName(source.substring(with: match.range(at: 1))) else { continue }
            let rest = NSRange(location: start, length: source.length - start)
            let end = source.rangeOfCharacter(from: queryValueEnd, range: rest).location
            let valueEnd = end == NSNotFound ? source.length : end
            guard valueEnd > start else { continue }
            result += source.substring(with: NSRange(location: copied, length: start - copied)) + mask
            copied = valueEnd
        }
        return result + source.substring(from: copied)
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
            case .transportError: "transportError"
            case .decodingError: "decodingError"
            case .cancelled: "cancelled"
            default: connectionKind(error)
        }
    }

    private static func connectionKind(_ error: JellyfinAPIError) -> String {
        switch error {
            case .networkUnavailable: "networkUnavailable"
            case .timeout: "timeout"
            case .sslError: "sslError"
            case .untrustedCertificate: "untrustedCertificate"
            case .insecureConnectionBlocked: "insecureConnectionBlocked"
            case .localNetworkDenied: "localNetworkDenied"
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
