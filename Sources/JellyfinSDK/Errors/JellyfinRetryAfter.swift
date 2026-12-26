import Foundation

/// The `Retry-After` header: a number of seconds, or a date (RFC 9110, section 10.2.3).
enum JellyfinRetryAfter {
    /// How long to wait from `now`; zero for a date that has passed. `nil` when the value cannot be read.
    static func seconds(from value: String, now: Date) -> TimeInterval? {
        let value = value.trimmingCharacters(in: .whitespaces)
        if let seconds = TimeInterval(value) { return seconds.isFinite && seconds >= 0 ? seconds : nil }
        return date(from: value, now: now).map { max(0, $0.timeIntervalSince(now)) }
    }

    /// IMF-fixdate, and the two obsolete forms that recipients must still accept: RFC 850 and `asctime`.
    private static let formats = ["EEE, dd MMM yyyy HH:mm:ss 'GMT'", "EEEE, dd-MMM-yy HH:mm:ss 'GMT'", "EEE MMM d HH:mm:ss yyyy"]

    private static func date(from value: String, now: Date) -> Date? {
        // `asctime` pads the day with a second space.
        let value = value.split(separator: " ").joined(separator: " ")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        // A two-digit year is never more than 50 years ahead.
        formatter.twoDigitStartDate = Calendar(identifier: .gregorian).date(byAdding: .year, value: -50, to: now)
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
}
