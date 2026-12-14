import Foundation

/// Dekodiert ein Element fehlertolerant: ungültige Einträge werden zu `nil`,
/// statt die ganze Liste scheitern zu lassen.
public struct Lossy<Value: Decodable>: Decodable {
    public let value: Value?

    public init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

extension Array {
    /// Entpackt eine Liste fehlertolerant dekodierter Elemente.
    public func unwrapped<V>() -> [V] where Element == Lossy<V> {
        compactMap(\.value)
    }
}

/// Akzeptiert String, Int, Double oder Bool und liefert immer einen String.
public struct FlexibleString: Decodable, Hashable, Sendable {
    public let value: String

    public init(_ value: String) { self.value = value }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            value = string
        } else if let int = try? container.decode(Int.self) {
            value = String(int)
        } else if let double = try? container.decode(Double.self) {
            value = String(double)
        } else if let bool = try? container.decode(Bool.self) {
            value = bool ? "true" : "false"
        } else if let array = try? container.decode([String].self) {
            value = array.joined(separator: ", ")
        } else {
            value = ""
        }
    }
}

/// Akzeptiert Zahlen als Int oder String.
public struct FlexibleInt: Decodable, Hashable, Sendable {
    public let value: Int?

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let int = try? container.decode(Int.self) {
            value = int
        } else if let double = try? container.decode(Double.self) {
            value = Int(double)
        } else if let string = try? container.decode(String.self) {
            value = Int(string.trimmingCharacters(in: .whitespaces)) ?? Double(string).map { Int($0) }
        } else {
            value = nil
        }
    }
}

/// Akzeptiert einen einzelnen String oder eine Liste von Strings (Internet-Archive-Metadaten).
public struct StringOrArray: Decodable, Hashable, Sendable {
    public let values: [String]

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            values = [string]
        } else if let array = try? container.decode([FlexibleString].self) {
            values = array.map(\.value)
        } else {
            values = []
        }
    }

    public var first: String? { values.first }
    public var joined: String { values.joined(separator: ", ") }
}

/// Merkt sich nur, ob ein JSON-Wert vorhanden und nicht leer ist.
public struct JSONPresence: Decodable, Hashable, Sendable {
    public let isPresent: Bool

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            isPresent = false
        } else if let array = try? container.decode([FlexibleString].self) {
            isPresent = !array.isEmpty
        } else if let string = try? container.decode(String.self) {
            isPresent = !string.isEmpty
        } else {
            isPresent = true
        }
    }
}
