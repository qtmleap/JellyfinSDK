import Foundation

/// JSON as Jellyfin reads and writes it: ISO 8601 dates, with or without fractional seconds.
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

    public static func date(from text: String) -> Date? {
        (try? fractionalStyle.parse(text)) ?? (try? wholeSecondStyle.parse(text))
    }

    public static func string(from date: Date) -> String {
        // The style truncates, so a date just below its millisecond would lose one. Round, then stay clear of the boundary.
        let milliseconds = (date.timeIntervalSince1970 * 1000).rounded()
        return fractionalStyle.format(Date(timeIntervalSince1970: milliseconds / 1000 + 0.0001))
    }

    private static let fractionalStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let wholeSecondStyle = Date.ISO8601FormatStyle()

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
