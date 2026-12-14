import Foundation

/// Ein Eintrag in einem ZIP-Archiv.
public struct ZipEntry: Sendable, Hashable {
    public let path: String
    public let method: UInt16
    public let compressedSize: UInt64
    public let uncompressedSize: UInt64
    public let localHeaderOffset: UInt64
    public let isEncrypted: Bool

    public var isDirectory: Bool { path.hasSuffix("/") }

    public var fileName: String {
        path.split(separator: "/").last.map(String.init) ?? path
    }
}

/// Liest ZIP-Archive (z. B. den Spotify-Datenexport oder Google Takeout), ohne sie ganz in den Speicher zu laden.
///
/// Unterstützt „stored“ und „deflate“ (das Entpacken übernimmt ein übergebener Inflater,
/// in der App das Compression-Framework) sowie ZIP64. Verschlüsselte Einträge werden übersprungen.
public final class ZipArchive {
    /// Entpackt rohe DEFLATE-Daten auf die angegebene Größe.
    public typealias Inflater = (_ compressed: Data, _ uncompressedSize: Int) throws -> Data

    public let entries: [ZipEntry]
    private let handle: FileHandle

    /// Erkennt ZIP-Dateien an der Signatur „PK\u{3}\u{4}“.
    public static func isZipFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: 4)) ?? Data()
        return header == Data([0x50, 0x4B, 0x03, 0x04])
    }

    public init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        do {
            entries = try Self.readCentralDirectory(handle)
        } catch {
            try? handle.close()
            throw error
        }
    }

    deinit {
        try? handle.close()
    }

    /// Liest den Inhalt eines Eintrags.
    public func data(for entry: ZipEntry, inflater: Inflater?) throws -> Data {
        guard !entry.isEncrypted else {
            throw KlangError.fileSystem("„\(entry.fileName)“ ist verschlüsselt.")
        }
        try handle.seek(toOffset: entry.localHeaderOffset)
        let header = try read(30)
        guard Self.uint32(header, 0) == 0x0403_4B50 else {
            throw KlangError.fileSystem("Das ZIP-Archiv ist beschädigt.")
        }
        let nameLength = UInt64(Self.uint16(header, 26))
        let extraLength = UInt64(Self.uint16(header, 28))
        try handle.seek(toOffset: entry.localHeaderOffset + 30 + nameLength + extraLength)
        let compressed = try read(Int(entry.compressedSize))
        switch entry.method {
        case 0:
            return compressed
        case 8:
            guard let inflater else { throw KlangError.unsupported }
            return try inflater(compressed, Int(entry.uncompressedSize))
        default:
            throw KlangError.fileSystem("„\(entry.fileName)“ verwendet ein nicht unterstütztes Kompressionsverfahren.")
        }
    }

    // MARK: - Interna

    private func read(_ count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        let data = try handle.read(upToCount: count) ?? Data()
        guard data.count == count else {
            throw KlangError.fileSystem("Das ZIP-Archiv ist unvollständig.")
        }
        return data
    }

    private static func readCentralDirectory(_ handle: FileHandle) throws -> [ZipEntry] {
        let fileSize = try handle.seekToEnd()
        let tailLength = min(fileSize, 22 + 65_535 + 20)
        try handle.seek(toOffset: fileSize - tailLength)
        let tail = try handle.read(upToCount: Int(tailLength)) ?? Data()

        // Ende des zentralen Verzeichnisses (von hinten suchen)
        guard tail.count >= 22,
              let eocd = stride(from: tail.count - 22, through: 0, by: -1).first(where: { uint32(tail, $0) == 0x0605_4B50 })
        else {
            throw KlangError.fileSystem("Die Datei ist kein gültiges ZIP-Archiv.")
        }
        var entryCount = UInt64(uint16(tail, eocd + 10))
        var directorySize = UInt64(uint32(tail, eocd + 12))
        var directoryOffset = UInt64(uint32(tail, eocd + 16))

        // ZIP64
        if directoryOffset == 0xFFFF_FFFF || entryCount == 0xFFFF || directorySize == 0xFFFF_FFFF {
            let locatorIndex = eocd - 20
            guard locatorIndex >= 0, uint32(tail, locatorIndex) == 0x0706_4B50 else {
                throw KlangError.fileSystem("Das ZIP64-Archiv ist beschädigt.")
            }
            let recordOffset = uint64(tail, locatorIndex + 8)
            try handle.seek(toOffset: recordOffset)
            let record = try handle.read(upToCount: 56) ?? Data()
            guard record.count == 56, uint32(record, 0) == 0x0606_4B50 else {
                throw KlangError.fileSystem("Das ZIP64-Archiv ist beschädigt.")
            }
            entryCount = uint64(record, 32)
            directorySize = uint64(record, 40)
            directoryOffset = uint64(record, 48)
        }

        guard directorySize < 512 * 1024 * 1024, directoryOffset + directorySize <= fileSize else {
            throw KlangError.fileSystem("Das ZIP-Archiv ist beschädigt.")
        }
        try handle.seek(toOffset: directoryOffset)
        let directory = try handle.read(upToCount: Int(directorySize)) ?? Data()

        var entries: [ZipEntry] = []
        entries.reserveCapacity(Int(min(entryCount, 100_000)))
        var offset = 0
        while offset + 46 <= directory.count, uint32(directory, offset) == 0x0201_4B50 {
            let flags = uint16(directory, offset + 8)
            let method = uint16(directory, offset + 10)
            var compressedSize = UInt64(uint32(directory, offset + 20))
            var uncompressedSize = UInt64(uint32(directory, offset + 24))
            let nameLength = Int(uint16(directory, offset + 28))
            let extraLength = Int(uint16(directory, offset + 30))
            let commentLength = Int(uint16(directory, offset + 32))
            var localOffset = UInt64(uint32(directory, offset + 42))
            let nameStart = offset + 46
            guard nameStart + nameLength + extraLength <= directory.count else { break }

            let nameData = directory.subdata(in: (directory.startIndex + nameStart)..<(directory.startIndex + nameStart + nameLength))
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)

            // ZIP64-Zusatzfeld: nur die Werte, die im Kopf auf 0xFFFFFFFF stehen
            var extraOffset = nameStart + nameLength
            let extraEnd = extraOffset + extraLength
            while extraOffset + 4 <= extraEnd {
                let headerID = uint16(directory, extraOffset)
                let size = Int(uint16(directory, extraOffset + 2))
                var field = extraOffset + 4
                if headerID == 0x0001 {
                    if uncompressedSize == 0xFFFF_FFFF, field + 8 <= extraEnd {
                        uncompressedSize = uint64(directory, field)
                        field += 8
                    }
                    if compressedSize == 0xFFFF_FFFF, field + 8 <= extraEnd {
                        compressedSize = uint64(directory, field)
                        field += 8
                    }
                    if localOffset == 0xFFFF_FFFF, field + 8 <= extraEnd {
                        localOffset = uint64(directory, field)
                    }
                }
                extraOffset += 4 + size
            }

            entries.append(ZipEntry(
                path: name,
                method: method,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localOffset,
                isEncrypted: flags & 0x1 != 0
            ))
            offset = nameStart + nameLength + extraLength + commentLength
        }
        return entries
    }

    static func uint16(_ data: Data, _ offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        guard base + 1 < data.endIndex, base >= data.startIndex else { return 0 }
        return UInt16(data[base]) | UInt16(data[base + 1]) << 8
    }

    static func uint32(_ data: Data, _ offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        guard base + 3 < data.endIndex, base >= data.startIndex else { return 0 }
        var value = UInt32(data[base])
        value |= UInt32(data[base + 1]) << 8
        value |= UInt32(data[base + 2]) << 16
        value |= UInt32(data[base + 3]) << 24
        return value
    }

    static func uint64(_ data: Data, _ offset: Int) -> UInt64 {
        UInt64(uint32(data, offset)) | UInt64(uint32(data, offset + 4)) << 32
    }
}

// MARK: - Auswahl relevanter Dateien

extension TransferFileParser {
    /// Ob eine Datei aus einem Archiv oder Ordner für die Übertragung relevant ist.
    /// Filtert z. B. Abos, Kommentare und Kontodaten aus Takeout bzw. dem Spotify-Export heraus.
    public static func isRelevantImportPath(_ path: String) -> Bool {
        let lowerPath = path.lowercased().replacingOccurrences(of: "\\", with: "/")
        let components = lowerPath.split(separator: "/").map(String.init)
        guard let fileName = components.last else { return false }
        if components.contains(where: { $0.hasPrefix("__macosx") }) || fileName.hasPrefix(".") {
            return false
        }
        let fileExtension = URL(fileURLWithPath: fileName).pathExtension
        guard supportedExtensions.contains(fileExtension) else { return false }
        let isTakeout = components.contains { $0.contains("youtube") } || components.contains("takeout")

        switch fileExtension {
        case "json":
            return fileName.hasPrefix("playlist")
                || fileName == "yourlibrary.json"
                || fileName.hasPrefix("streaminghistory")
                || fileName.hasPrefix("streaming_history_audio")
                || fileName.hasPrefix("endsong")
                || fileName == "watch-history.json"
        case "csv", "tsv":
            if isTakeout {
                return (components.contains("playlists") && fileName != "playlists.csv")
                    || fileName == "music library songs.csv"
            }
            return true
        case "txt":
            return !fileName.contains("readme") && !fileName.contains("read me")
        default:
            return true
        }
    }

    /// Liest alle relevanten Dateien eines ZIP-Archivs.
    /// - Parameter maxEntrySize: Größere Einträge werden übersprungen (Schutz vor sehr großen Dateien).
    public static func parseArchive(
        _ archive: ZipArchive,
        archiveName: String,
        service: TransferService,
        inflater: ZipArchive.Inflater?,
        maxEntrySize: UInt64 = 64 * 1024 * 1024
    ) -> TransferParseResult {
        var result = TransferParseResult()
        var parsedFiles = 0
        var hasHTMLHistory = false
        for entry in archive.entries where !entry.isDirectory {
            let lower = entry.fileName.lowercased()
            if lower == "watch-history.html" { hasHTMLHistory = true }
            guard isRelevantImportPath(entry.path) else { continue }
            guard entry.uncompressedSize <= maxEntrySize else {
                result.warnings.append("„\(entry.fileName)“ ist zu groß und wurde übersprungen.")
                continue
            }
            do {
                let data = try archive.data(for: entry, inflater: inflater)
                result.merge(parse(data: data, fileName: entry.fileName, service: service))
                parsedFiles += 1
            } catch {
                result.warnings.append("„\(entry.fileName)“ konnte nicht entpackt werden: \(KlangError(error).localizedDescription)")
            }
        }
        if hasHTMLHistory, !result.history.values.contains(where: { $0.entry.youtubeVideoID != nil }) {
            result.warnings.append("Der YouTube-Verlauf liegt als HTML vor. Für „Meistgehört“ wähle in Google Takeout beim Verlauf das Format JSON.")
        }
        if parsedFiles == 0 {
            result.warnings.append("„\(archiveName)“ enthält keine bekannten Exportdateien (Spotify-Datenexport, Google Takeout, CSV, M3U).")
        }
        return result
    }
}
