import Foundation

/// Führt eine Operation mit Zeitlimit aus.
public func withTimeout<T: Sendable>(
    seconds: Double,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask {
            try await operation()
        }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw KlangError.timeout
        }
        defer { group.cancelAll() }
        guard let result = try await group.next() else {
            throw KlangError.timeout
        }
        return result
    }
}

/// Führt eine Operation aus und liefert bei Fehlern einen Ersatzwert.
public func resultOrDefault<T: Sendable>(
    _ defaultValue: T,
    timeout: Double = 12,
    _ operation: @escaping @Sendable () async throws -> T
) async -> T {
    do {
        return try await withTimeout(seconds: timeout, operation: operation)
    } catch {
        return defaultValue
    }
}

/// Einfacher, threadsicherer Speicher mit Ablaufzeit für API-Antworten.
public actor ExpiringCache<Key: Hashable & Sendable, Value: Sendable> {
    private struct Entry {
        let value: Value
        let expires: Date
    }

    private var storage: [Key: Entry] = [:]
    private let lifetime: TimeInterval
    private let maxEntries: Int

    public init(lifetime: TimeInterval, maxEntries: Int = 200) {
        self.lifetime = lifetime
        self.maxEntries = maxEntries
    }

    public func value(for key: Key) -> Value? {
        guard let entry = storage[key] else { return nil }
        if entry.expires < Date() {
            storage[key] = nil
            return nil
        }
        return entry.value
    }

    public func insert(_ value: Value, for key: Key) {
        if storage.count >= maxEntries {
            let now = Date()
            storage = storage.filter { $0.value.expires > now }
            if storage.count >= maxEntries, let anyKey = storage.keys.first {
                storage[anyKey] = nil
            }
        }
        storage[key] = Entry(value: value, expires: Date().addingTimeInterval(lifetime))
    }

    public func removeAll() {
        storage.removeAll()
    }

    /// Liefert den gecachten Wert oder lädt ihn neu.
    public func value(for key: Key, orLoad loader: @Sendable () async throws -> Value) async throws -> Value {
        if let cached = value(for: key) { return cached }
        let fresh = try await loader()
        insert(fresh, for: key)
        return fresh
    }
}

/// Deterministischer Zufallsgenerator (SplitMix64) – z. B. für wöchentlich stabile Mixe.
public struct SeededRandomGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed &+ 0x9E37_79B9_7F4A_7C15
    }

    public init(seedString: String) {
        var hash: UInt64 = 1_469_598_103_934_665_603
        for byte in seedString.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        self.init(seed: hash)
    }

    public mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension Array {
    /// Entfernt Duplikate anhand eines Schlüssels (erstes Vorkommen bleibt).
    public func uniqued<Key: Hashable>(by key: (Element) -> Key) -> [Element] {
        var seen = Set<Key>()
        var result: [Element] = []
        result.reserveCapacity(count)
        for element in self where seen.insert(key(element)).inserted {
            result.append(element)
        }
        return result
    }

    /// Mischt mehrere Listen reißverschlussartig: a1, b1, c1, a2, b2 …
    public static func interleaving(_ lists: [[Element]]) -> [Element] {
        var result: [Element] = []
        let maxCount = lists.map(\.count).max() ?? 0
        for index in 0..<maxCount {
            for list in lists where index < list.count {
                result.append(list[index])
            }
        }
        return result
    }
}
