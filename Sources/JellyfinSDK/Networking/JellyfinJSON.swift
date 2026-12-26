import Foundation

/// JSON as Jellyfin reads and writes it: ISO 8601 dates, with or without fractional seconds and time zone.
public enum JellyfinJSON {
    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = date(from: text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unrecognized date")
            }
            return date
        }
        return decoder
    }

    public static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(string(from: date))
        }
        return encoder
    }

    /// Reads a complete ISO 8601 timestamp. One without a time zone is in UTC, as Jellyfin means it.
    public static func date(from text: String) -> Date? {
        let text = expandingShortOffset(text)
        for style in decodingStyles {
            // `parse(_:)` would accept anything after the timestamp.
            if let match = text.wholeMatch(of: style) { return match.output }
        }
        return nil
    }

    /// `+02` becomes `+02:00`, which is the only form Foundation reads before iOS 18 and macOS 15.
    private static func expandingShortOffset(_ text: String) -> String {
        let offset = text.suffix(3)
        guard let sign = offset.first, sign == "+" || sign == "-", offset.dropFirst().allSatisfy(\.isNumber) else { return text }
        return text + ":00"
    }

    public static func string(from date: Date) -> String {
        // The style truncates, so a date just below its millisecond would lose one. Round, then stay clear of the boundary.
        let milliseconds = (date.timeIntervalSince1970 * 1000).rounded()
        return fractionalStyle.format(Date(timeIntervalSince1970: milliseconds / 1000 + 0.0001))
    }

    private static let fractionalStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let wholeSecondStyle = Date.ISO8601FormatStyle()
    /// The most common first. The last two have no time zone; the styles default to UTC.
    private static let decodingStyles = [
        fractionalStyle,
        wholeSecondStyle,
        fractionalStyle.year().month().day().time(includingFractionalSeconds: true),
        wholeSecondStyle.year().month().day().time(includingFractionalSeconds: false),
    ]

    /// Decodes a successful response. An empty body becomes `nil` for optional types.
    static func decode<Response: Decodable>(
        _ type: Response.Type,
        from data: Data,
        statusCode: Int,
        emptyResponseCodes: Set<Int>,
    ) throws -> Response {
        if let empty = JellyfinEmptyResponse() as? Response { return empty }
        if data.isEmpty, !emptyResponseCodes.contains(statusCode) {
            throw JellyfinAPIError.decodingError(kind: "empty response")
        }
        if let raw = data as? Response { return raw }
        if data.isEmpty, let missing = try? decoder.decode(type, from: Data("null".utf8)) { return missing }
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw JellyfinAPIError.decodingError(kind: JellyfinLogRedactor.errorKind(error))
        }
    }
}
