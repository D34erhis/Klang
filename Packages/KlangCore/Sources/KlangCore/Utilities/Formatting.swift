import Foundation

/// Deutsche Formatierungen für Dauer, Zahlen und Datumsangaben.
public enum KlangFormat {
    /// „3:45“ bzw. „1:02:03“. Negative Werte werden mit Minus dargestellt („-1:23“).
    public static func duration(_ seconds: TimeInterval?) -> String {
        guard let seconds, seconds.isFinite else { return "--:--" }
        let negative = seconds < 0
        let total = Int(abs(seconds).rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        let body: String
        if hours > 0 {
            body = "\(hours):\(pad(minutes)):\(pad(secs))"
        } else {
            body = "\(minutes):\(pad(secs))"
        }
        return negative ? "-\(body)" : body
    }

    /// Gesamtdauer in Worten: „1 Std. 12 Min.“, „45 Minuten“, „1 Minute“.
    public static func longDuration(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int((seconds / 60).rounded())
        if totalMinutes >= 60 {
            let hours = totalMinutes / 60
            let minutes = totalMinutes % 60
            return minutes == 0 ? "\(hours) Std." : "\(hours) Std. \(minutes) Min."
        }
        if totalMinutes == 1 { return "1 Minute" }
        return "\(max(totalMinutes, 0)) Minuten"
    }

    /// „12 Titel“, „1 Titel“.
    public static func trackCount(_ count: Int) -> String {
        count == 1 ? "1 Titel" : "\(count) Titel"
    }

    /// Kompakte Zahl: „999“, „12.345“, „1,2 Mio.“, „3,4 Mrd.“
    public static func compactNumber(_ value: Int) -> String {
        let absValue = abs(value)
        if absValue >= 1_000_000_000 {
            return decimal(Double(value) / 1_000_000_000) + " Mrd."
        }
        if absValue >= 1_000_000 {
            return decimal(Double(value) / 1_000_000) + " Mio."
        }
        return grouped(value)
    }

    /// Tausendertrennung mit Punkt: 12345 → „12.345“.
    public static func grouped(_ value: Int) -> String {
        let digits = String(abs(value))
        var result = ""
        for (index, character) in digits.reversed().enumerated() {
            if index > 0 && index % 3 == 0 { result.append(".") }
            result.append(character)
        }
        return (value < 0 ? "-" : "") + String(result.reversed())
    }

    /// „1.234 Wiedergaben“ bzw. „1,2 Mio. Wiedergaben“.
    public static func plays(_ value: Int) -> String {
        value == 1 ? "1 Wiedergabe" : "\(compactNumber(value)) Wiedergaben"
    }

    /// „1.234 Follower“.
    public static func followers(_ value: Int) -> String {
        "\(compactNumber(value)) Follower"
    }

    /// Relatives Datum für Verlauf-Abschnitte: „Heute“, „Gestern“, „Montag“, „12. März 2026“.
    public static func historySectionTitle(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Heute" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Gestern"
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days < 7 {
            return weekdayName(calendar.component(.weekday, from: date))
        }
        return longDate(date, calendar: calendar)
    }

    /// „12. März 2026“
    public static func longDate(_ date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.day, .month, .year], from: date)
        guard let day = components.day, let month = components.month, let year = components.year else { return "" }
        return "\(day). \(monthName(month)) \(year)"
    }

    public static func monthName(_ month: Int) -> String {
        let names = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli",
                     "August", "September", "Oktober", "November", "Dezember"]
        guard (1...12).contains(month) else { return "" }
        return names[month - 1]
    }

    public static func weekdayName(_ weekday: Int) -> String {
        let names = ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"]
        guard (1...7).contains(weekday) else { return "" }
        return names[weekday - 1]
    }

    /// Dateigröße: „12,3 MB“.
    public static func fileSize(_ bytes: Int64) -> String {
        let value = Double(bytes)
        if value >= 1_073_741_824 { return decimal(value / 1_073_741_824) + " GB" }
        if value >= 1_048_576 { return decimal(value / 1_048_576) + " MB" }
        if value >= 1024 { return decimal(value / 1024) + " KB" }
        return "\(bytes) Byte"
    }

    private static func pad(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    /// Eine Nachkommastelle mit deutschem Komma, ohne „,0“.
    private static func decimal(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        let integerPart = Int(rounded)
        let fraction = Int((abs(rounded - Double(integerPart)) * 10).rounded())
        return "\(integerPart),\(fraction)"
    }
}
