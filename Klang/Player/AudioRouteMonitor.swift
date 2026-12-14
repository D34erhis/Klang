import AVFoundation
import Observation
import UIKit

/// Ein Audio-Ausgabegerät (iPhone-Lautsprecher, Bluetooth-Kopfhörer, AirPlay, CarPlay …).
struct AudioOutputDevice: Equatable {
    enum Kind: Equatable {
        case speaker
        case receiver
        case wiredHeadphones
        case usb
        case bluetooth
        case airPlay
        case carPlay
        case hdmi
        case other
    }

    /// Wie verlustfrei das Gerät angebunden ist.
    enum LosslessSupport: Equatable {
        /// Kabel, USB-DAC, interner Lautsprecher: verlustfrei bis zur Auflösung des Geräts.
        case full
        /// AirPlay: Übertragung in CD-Qualität (16 Bit/44,1 kHz).
        case cdQuality
        /// Bluetooth: verlustbehaftet (AAC/SBC).
        case lossy
        case unknown
    }

    var name: String
    var kind: Kind
    var uid: String

    static let builtIn = AudioOutputDevice(name: "iPhone", kind: .speaker, uid: "builtin")

    init(name: String, kind: Kind, uid: String) {
        self.name = name
        self.kind = kind
        self.uid = uid
    }

    init(port: AVAudioSessionPortDescription) {
        name = port.portName
        uid = port.uid
        switch port.portType {
        case .builtInSpeaker: kind = .speaker
        case .builtInReceiver: kind = .receiver
        case .headphones, .lineOut: kind = .wiredHeadphones
        case .usbAudio: kind = .usb
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: kind = .bluetooth
        case .airPlay: kind = .airPlay
        case .carAudio: kind = .carPlay
        case .HDMI: kind = .hdmi
        default: kind = .other
        }
    }

    /// Gerät außerhalb des iPhones.
    var isExternal: Bool { kind != .speaker && kind != .receiver }

    var isWireless: Bool { kind == .bluetooth || kind == .airPlay }

    var losslessSupport: LosslessSupport {
        switch kind {
        case .speaker, .receiver, .wiredHeadphones, .usb, .hdmi: return .full
        case .airPlay: return .cdQuality
        case .bluetooth: return .lossy
        case .carPlay, .other: return .unknown
        }
    }

    /// Anzeigename („iPhone“ statt „Lautsprecher“).
    var displayName: String {
        switch kind {
        case .speaker, .receiver: return "iPhone"
        default: return name
        }
    }

    var typeDescription: String {
        switch kind {
        case .speaker: return "iPhone-Lautsprecher"
        case .receiver: return "iPhone-Hörmuschel"
        case .wiredHeadphones: return "Kabelgebundene Kopfhörer"
        case .usb: return "USB-Audio"
        case .bluetooth: return "Bluetooth"
        case .airPlay: return "AirPlay"
        case .carPlay: return "CarPlay"
        case .hdmi: return "HDMI"
        case .other: return "Audioausgang"
        }
    }

    /// Passendes SF Symbol (mit Prüfung, ob das Symbol auf dem System vorhanden ist).
    var symbolName: String {
        let lower = name.lowercased()
        let candidates: [String]
        switch kind {
        case .speaker, .receiver:
            candidates = ["iphone"]
        case .wiredHeadphones, .usb:
            candidates = ["headphones"]
        case .bluetooth:
            if lower.contains("airpods pro") {
                candidates = ["airpodspro", "airpods", "headphones"]
            } else if lower.contains("airpods max") {
                candidates = ["airpodsmax", "airpods.max", "headphones"]
            } else if lower.contains("airpods") {
                candidates = ["airpods", "headphones"]
            } else if lower.contains("beats") {
                candidates = ["beats.headphones", "headphones"]
            } else if Self.speakerKeywords.contains(where: { lower.contains($0) }) {
                candidates = ["hifispeaker.fill", "speaker.wave.2.fill"]
            } else if Self.carKeywords.contains(where: { lower.contains($0) }) {
                candidates = ["car.fill"]
            } else {
                candidates = ["headphones"]
            }
        case .airPlay:
            if lower.contains("homepod") {
                candidates = ["homepod.fill", "hifispeaker.fill"]
            } else if lower.contains("tv") {
                candidates = ["appletv.fill", "tv"]
            } else {
                candidates = ["airplayaudio"]
            }
        case .carPlay:
            candidates = ["car.fill"]
        case .hdmi:
            candidates = ["tv"]
        case .other:
            candidates = ["speaker.wave.2.fill"]
        }
        return candidates.first { UIImage(systemName: $0) != nil } ?? "speaker.wave.2.fill"
    }

    private static let speakerKeywords = ["speaker", "lautsprecher", "box", "jbl", "boom", "soundlink", "sonos", "bose", "marshall", "ue ", "soundcore", "homepod"]
    private static let carKeywords = ["car", "auto", "vw", "bmw", "audi", "mercedes", "ford", "toyota", "skoda", "seat", "opel", "tesla", "uconnect", "sync"]
}

/// Beobachtet das aktuelle Ausgabegerät und meldet neu verbundene oder getrennte Geräte.
@MainActor
@Observable
final class AudioRouteMonitor {
    private(set) var current: AudioOutputDevice = .builtIn

    /// Neues Gerät verbunden (z. B. Bluetooth-Kopfhörer eingeschaltet).
    @ObservationIgnored var onDeviceConnected: ((AudioOutputDevice) -> Void)?

    @ObservationIgnored private var observer: NSObjectProtocol?

    init() {
        refresh()
        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let reasonValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                guard let self else { return }
                let previous = self.current
                self.refresh()
                let reason = reasonValue.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
                if reason == .newDeviceAvailable, self.current.isExternal, self.current != previous {
                    self.onDeviceConnected?(self.current)
                }
            }
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func refresh() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let device = outputs.first.map(AudioOutputDevice.init(port:)) ?? .builtIn
        if device != current {
            current = device
        }
    }
}
