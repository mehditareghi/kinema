import Foundation

enum PlaybillJSON {
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(decodeDate)
        return decoder
    }

    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let internet: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// Calendar-only days (TMDB `air_date`) → local start-of-day, never UTC midnight.
    private static let dateOnlyLocal: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private static func decodeDate(_ decoder: Decoder) throws -> Date {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if let date = parseDateString(raw) {
            return date
        }
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "Unrecognized date: \(raw)"
        )
    }

    /// Parses timestamps and calendar dates.
    /// `yyyy-MM-dd` and legacy `…T00:00:00Z` air/catalog dates keep the Y-M-D as a local calendar day
    /// so US time zones don’t slip Friday → Thursday.
    static func parseDateString(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.count == 10, trimmed[trimmed.index(trimmed.startIndex, offsetBy: 4)] == "-",
           let local = dateOnlyLocal.date(from: trimmed) {
            return local
        }

        if let date = fractional.date(from: trimmed) ?? internet.date(from: trimmed) {
            if isUTCMidnight(date) {
                let parts = utcCalendar.dateComponents([.year, .month, .day], from: date)
                if let year = parts.year, let month = parts.month, let day = parts.day,
                   let local = localStartOfDay(year: year, month: month, day: day) {
                    return local
                }
            }
            return date
        }

        // Prefix form: "2025-12-19T00:00:00Z" already handled; also accept bare date with junk.
        if trimmed.count >= 10 {
            let prefix = String(trimmed.prefix(10))
            if let local = dateOnlyLocal.date(from: prefix) {
                return local
            }
        }
        return nil
    }

    private static func isUTCMidnight(_ date: Date) -> Bool {
        let parts = utcCalendar.dateComponents([.hour, .minute, .second], from: date)
        return parts.hour == 0 && parts.minute == 0 && (parts.second ?? 0) == 0
    }

    private static func localStartOfDay(year: Int, month: Int, day: Int) -> Date? {
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = day
        return Calendar.current.date(from: parts)
    }
}
