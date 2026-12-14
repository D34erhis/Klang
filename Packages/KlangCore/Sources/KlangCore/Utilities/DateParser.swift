import Foundation

/// Robuster Datums-Parser für die unterschiedlichen Formate der APIs.
public enum DateParser {
    private static let lock = NSLock()

    private static let isoSeconds: DateFormatter = makeFormatter("yyyy-MM-dd'T'HH:mm:ss")
    private static let isoSpace: DateFormatter = makeFormatter("yyyy-MM-dd HH:mm:ss")
    private static let dayOnly: DateFormatter = makeFormatter("yyyy-MM-dd")
    private static let yearMonth: DateFormatter = makeFormatter("yyyy-MM")
    private static let yearOnly: DateFormatter = makeFormatter("yyyy")
    private static let javaScriptStyle: DateFormatter = makeFormatter("EEE MMM dd yyyy HH:mm:ss")

    private static func makeFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter
    }

    /// Parst u. a. `2026-12-08T19:21:28.519588Z`, `2012-03-21`, `2012`,
    /// `Fri Jan 01 2021 00:00:00 GMT+0000 (…)`.
    public static func parse(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let string = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !string.isEmpty else { return nil }

        lock.lock()
        defer { lock.unlock() }

        if string.count >= 19 {
            let prefix = String(string.prefix(19))
            if let date = isoSeconds.date(from: prefix) { return date }
            if let date = isoSpace.date(from: prefix) { return date }
        }
        if string.count >= 24, let date = javaScriptStyle.date(from: String(string.prefix(24))) {
            return date
        }
        if string.count >= 10, let date = dayOnly.date(from: String(string.prefix(10))) {
            return date
        }
        if string.count == 7, let date = yearMonth.date(from: string) {
            return date
        }
        if string.count >= 4, let date = yearOnly.date(from: String(string.prefix(4))) {
            return date
        }
        return nil
    }
}
