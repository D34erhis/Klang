import Foundation

/// Findet MP3-Rahmen in Ausschnitten einer Datei.
///
/// Für AutoMix werden von Streams nur Anfang und Ende per HTTP-Range geladen. Ein Ausschnitt
/// vom Dateiende beginnt mitten in einem Rahmen; dieser Scanner sucht den ersten Rahmen,
/// auf den weitere gültige Rahmen folgen, damit der Decoder sauber einsteigt.
/// Am Dateianfang überspringt er ID3v2-Tags (oft mit eingebettetem Cover, mehrere 100 KB).
public enum MPEGAudioScanner {
    /// Länge eines ID3v2-Tags am Anfang der Daten (inklusive Kopf und Fußzeile), sonst 0.
    public static func id3TagSize(_ data: Data) -> Int {
        guard data.count >= 10 else { return 0 }
        let bytes = [UInt8](data.prefix(10))
        guard bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 else { return 0 } // "ID3"
        let sizeBytes = bytes[6...9]
        guard sizeBytes.allSatisfy({ $0 < 0x80 }) else { return 0 }
        let size = sizeBytes.reduce(0) { ($0 << 7) | Int($1) }
        let hasFooter = bytes[5] & 0x10 != 0
        return 10 + size + (hasFooter ? 10 : 0)
    }

    /// Position des ersten Rahmens, auf den mindestens `chain - 1` weitere gültige Rahmen folgen.
    public static func firstFrameOffset(in data: Data, chain: Int = 3) -> Int? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { return nil }
        var offset = 0
        while offset + 4 <= bytes.count {
            if bytes[offset] == 0xFF, bytes[offset + 1] & 0xE0 == 0xE0,
               let header = FrameHeader(bytes: bytes, at: offset) {
                var position = offset + header.length
                var found = 1
                var consistent = true
                while found < chain {
                    guard position + 4 <= bytes.count else { break }
                    guard let next = FrameHeader(bytes: bytes, at: position),
                          next.sampleRate == header.sampleRate, next.layer == header.layer else {
                        consistent = false
                        break
                    }
                    found += 1
                    position += next.length
                }
                // Am Datenende darf die Kette kürzer sein, solange alles Gefundene passt.
                let reachedEnd = position + 4 > bytes.count
                if consistent, found >= chain || (reachedEnd && found >= min(chain, 2)) {
                    return offset
                }
            }
            offset += 1
        }
        return nil
    }

    /// Kopf eines MPEG-Audio-Rahmens.
    struct FrameHeader: Equatable {
        let version: Int // 1, 2 oder 25 (MPEG 2.5)
        let layer: Int   // 1, 2, 3
        let bitrate: Int // bit/s
        let sampleRate: Int
        let length: Int  // Bytes inklusive Kopf

        init?(bytes: [UInt8], at offset: Int) {
            guard offset + 4 <= bytes.count else { return nil }
            let b1 = bytes[offset + 1]
            let b2 = bytes[offset + 2]
            guard bytes[offset] == 0xFF, b1 & 0xE0 == 0xE0 else { return nil }

            switch (b1 >> 3) & 0x03 {
            case 0: version = 25
            case 2: version = 2
            case 3: version = 1
            default: return nil
            }
            switch (b1 >> 1) & 0x03 {
            case 1: layer = 3
            case 2: layer = 2
            case 3: layer = 1
            default: return nil
            }

            let bitrateIndex = Int(b2 >> 4)
            let sampleRateIndex = Int((b2 >> 2) & 0x03)
            guard bitrateIndex > 0, bitrateIndex < 15, sampleRateIndex < 3 else { return nil }

            let table: [Int]
            switch (version, layer) {
            case (1, 1): table = [32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448]
            case (1, 2): table = [32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384]
            case (1, _): table = [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
            case (_, 1): table = [32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256]
            default: table = [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
            }
            bitrate = table[bitrateIndex - 1] * 1000

            let rates: [Int]
            switch version {
            case 1: rates = [44_100, 48_000, 32_000]
            case 2: rates = [22_050, 24_000, 16_000]
            default: rates = [11_025, 12_000, 8_000]
            }
            sampleRate = rates[sampleRateIndex]

            let padding = Int((b2 >> 1) & 0x01)
            switch layer {
            case 1:
                length = (12 * bitrate / sampleRate + padding) * 4
            case 3 where version != 1:
                length = 72 * bitrate / sampleRate + padding
            default:
                length = 144 * bitrate / sampleRate + padding
            }
            guard length >= 24 else { return nil }
        }
    }
}
