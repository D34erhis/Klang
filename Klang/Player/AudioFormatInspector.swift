import AVFoundation
import CoreMedia

/// Technisches Format des gerade gespielten Titels (für die Lossless-Anzeige).
struct AudioFormatInfo: Equatable {
    enum Codec: Equatable {
        case flac
        case alac
        case pcm
        case mp3
        case aac
        case opus
        case vorbis
        case other

        var displayName: String {
            switch self {
            case .flac: return "FLAC"
            case .alac: return "ALAC"
            case .pcm: return "PCM"
            case .mp3: return "MP3"
            case .aac: return "AAC"
            case .opus: return "Opus"
            case .vorbis: return "Vorbis"
            case .other: return "Audio"
            }
        }

        var isLossless: Bool {
            self == .flac || self == .alac || self == .pcm
        }
    }

    var codec: Codec
    var sampleRate: Double
    var bitDepth: Int?
    /// Datenrate in Bit/s (bei verlustbehafteten Formaten).
    var bitRate: Double?
    var channels: Int

    var isLossless: Bool { codec.isLossless }

    /// Hi-Res: mehr als 16 Bit oder mehr als 48 kHz.
    var isHiRes: Bool {
        isLossless && ((bitDepth ?? 16) > 16 || sampleRate > 48_000)
    }

    /// „16 Bit/44,1 kHz“
    var resolutionText: String? {
        guard sampleRate > 0 else { return nil }
        let kiloHertz = sampleRate / 1000
        let rate = kiloHertz.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", kiloHertz)
            : String(format: "%.1f", kiloHertz).replacingOccurrences(of: ".", with: ",")
        if let bitDepth {
            return "\(bitDepth) Bit/\(rate) kHz"
        }
        return "\(rate) kHz"
    }

    /// „FLAC · 16 Bit/44,1 kHz“ bzw. „MP3 · 96 kbit/s“
    var summary: String {
        var parts = [codec.displayName]
        if isLossless {
            if let resolutionText { parts.append(resolutionText) }
        } else if let bitRate, bitRate > 0 {
            parts.append("\(Int((bitRate / 1000).rounded())) kbit/s")
        } else if let resolutionText {
            parts.append(resolutionText)
        }
        return parts.joined(separator: " · ")
    }

    var badgeTitle: String {
        isHiRes ? "Hi-Res Lossless" : "Lossless"
    }
}

enum AudioFormatInspector {
    /// Liest Codec, Abtastrate und Bittiefe der ersten Audiospur.
    static func inspect(_ asset: AVAsset) async -> AudioFormatInfo? {
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let descriptions = try? await track.load(.formatDescriptions),
              let description = descriptions.first,
              let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee
        else { return nil }

        let dataRate = try? await track.load(.estimatedDataRate)
        let codec = codec(for: basic.mFormatID)
        var bitDepth: Int?
        switch codec {
        case .flac, .alac:
            // Gleiche Kennzeichnung für FLAC und ALAC: 1 = 16, 2 = 20, 3 = 24, 4 = 32 Bit
            switch basic.mFormatFlags {
            case 1: bitDepth = 16
            case 2: bitDepth = 20
            case 3: bitDepth = 24
            case 4: bitDepth = 32
            default: bitDepth = nil
            }
        case .pcm:
            bitDepth = basic.mBitsPerChannel > 0 ? Int(basic.mBitsPerChannel) : nil
        default:
            bitDepth = nil
        }
        return AudioFormatInfo(
            codec: codec,
            sampleRate: basic.mSampleRate,
            bitDepth: bitDepth,
            bitRate: dataRate.map { Double($0) }.flatMap { $0 > 0 ? $0 : nil },
            channels: Int(basic.mChannelsPerFrame)
        )
    }

    static func codec(for formatID: AudioFormatID) -> AudioFormatInfo.Codec {
        switch formatID {
        case kAudioFormatFLAC: return .flac
        case kAudioFormatAppleLossless: return .alac
        case kAudioFormatLinearPCM: return .pcm
        case kAudioFormatMPEGLayer3: return .mp3
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatMPEG4AAC_LD, kAudioFormatMPEG4AAC_ELD:
            return .aac
        case kAudioFormatOpus: return .opus
        default:
            // „vorb“ (Ogg Vorbis) ist nicht als Konstante verfügbar
            return formatID == 0x766F_7262 ? .vorbis : .other
        }
    }
}
