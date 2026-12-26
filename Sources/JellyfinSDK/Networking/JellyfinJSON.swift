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
    /// - Returns: `nil` also for a day, time or offset that does not exist, such as 30 February, 24:00:00, a leap second or
    ///   `+00:60`.
    public static func date(from text: String) -> Date? {
        let text = expandingShortOffset(text)
        for style in decodingStyles {
            // `parse(_:)` would accept anything after the timestamp.
            if let match = text.wholeMatch(of: style) { return exists(text) ? match.output : nil }
        }
        return nil
    }

    /// Whether the day, time and offset in `text` exist. The styles carry any excess over: 30 February becomes 2 March.
    ///
    /// Counts the days itself because Foundation's calendar is Julian before 1582, while the server's is always Gregorian.
    /// - Parameter text: A timestamp that one of the styles has read, so it starts with the six numbers from year to second.
    private static func exists(_ text: String) -> Bool {
        let numbers = text.split(maxSplits: 6) { !("0" ... "9").contains($0) }.prefix(6).compactMap { Int($0) }
        guard numbers.count == 6 else { return false }
        let (year, month, day) = (numbers[0], numbers[1], numbers[2])
        guard year >= 1, (1 ... 12).contains(month), (1 ... days(inMonth: month, of: year)).contains(day) else { return false }
        return numbers[3] < 24 && numbers[4] < 60 && numbers[5] < 60 && offsetExists(text)
    }

    /// Whether the offset at the end of `text`, if any, has hours up to 23 and minutes and seconds up to 59. The styles read
    /// 60 minutes as an hour.
    private static func offsetExists(_ text: String) -> Bool {
        // From the time on, because the date contains "-" as well.
        let time = text.drop { $0 != ":" }
        guard let sign = time.lastIndex(where: { $0 == "+" || $0 == "-" }) else { return true }
        let offset = time[time.index(after: sign)...]
        guard let match = offset.wholeMatch(of: /(\d\d?)(?::?(\d\d?))?(?::?(\d\d?))?/) else { return false }
        let numbers = [match.1, match.2 ?? "0", match.3 ?? "0"].compactMap { Int($0) }
        return numbers.count == 3 && numbers[0] < 24 && numbers[1] < 60 && numbers[2] < 60
    }

    private static func days(inMonth month: Int, of year: Int) -> Int {
        switch month {
            case 2: year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400)) ? 29 : 28
            case 4, 6, 9, 11: 30
            default: 31
        }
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
