import Foundation

/// Lizenzinformation eines Titels oder Albums (meist Creative Commons).
public struct License: Codable, Hashable, Sendable {
    public var name: String
    public var url: URL?

    public init(name: String, url: URL?) {
        self.name = name
        self.url = url
    }

    /// Erkennt Creative-Commons-Lizenzen anhand ihrer URL,
    /// z. B. `http://creativecommons.org/licenses/by-nc-nd/3.0/` → „CC BY-NC-ND 3.0“.
    public static func creativeCommons(fromURLString string: String?) -> License? {
        guard let string, !string.isEmpty else { return nil }
        let lower = string.lowercased()
        let url = URL(string: string)
        if lower.contains("publicdomain/zero") {
            return License(name: "CC0 (gemeinfrei)", url: url)
        }
        if lower.contains("publicdomain") {
            return License(name: "Gemeinfrei", url: url)
        }
        guard lower.contains("creativecommons.org/licenses/") else {
            return License(name: "Siehe Quelle", url: url)
        }
        let parts = lower
            .components(separatedBy: "creativecommons.org/licenses/")
            .last?
            .split(separator: "/")
            .map(String.init) ?? []
        guard let code = parts.first, !code.isEmpty else {
            return License(name: "Creative Commons", url: url)
        }
        let version = parts.count > 1 ? parts[1] : nil
        return creativeCommons(code: code, version: version, url: url)
    }

    /// Baut eine CC-Lizenz aus Kürzel und Version, z. B. „by-nc-sa“, „3.0“.
    public static func creativeCommons(code: String, version: String?, url: URL? = nil) -> License {
        let lower = code.lowercased()
        if lower == "cc0" {
            return License(name: "CC0 (gemeinfrei)", url: url ?? URL(string: "https://creativecommons.org/publicdomain/zero/1.0/"))
        }
        if lower == "pdm" {
            return License(name: "Gemeinfrei", url: url ?? URL(string: "https://creativecommons.org/publicdomain/mark/1.0/"))
        }
        let upper = code.uppercased()
        var name = "CC \(upper)"
        if let version, !version.isEmpty {
            name += " \(version)"
        }
        let resolvedURL = url ?? URL(string: "https://creativecommons.org/licenses/\(lower)/\(version ?? "4.0")/")
        return License(name: name, url: resolvedURL)
    }

    /// Ob die Lizenz die nicht-kommerzielle Weitergabe (und damit Offline-Speicherung) erlaubt.
    public var allowsOfflineCopy: Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("cc") || lower.contains("gemeinfrei")
    }
}
