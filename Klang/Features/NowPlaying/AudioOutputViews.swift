import SwiftUI
import KlangCore

/// Ausgabe-Schaltfläche im Player: zeigt das aktuelle Gerät (AirPods, Lautsprecher, Auto …)
/// und öffnet die System-Auswahl für AirPlay- und Bluetooth-Geräte.
struct OutputRouteButton: View {
    @Environment(AudioRouteMonitor.self) private var route

    var body: some View {
        let device = route.current
        ZStack {
            Image(systemName: device.isExternal ? device.symbolName : "airplayaudio")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(device.isExternal ? Color.white : Color.white.opacity(0.75))
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            // Das System-Steuerelement liegt unsichtbar darüber und öffnet die Geräteauswahl.
            AirPlayButton(tint: .clear, activeTint: .clear)
                .accessibilityLabel("Ausgabegerät wählen")
                .accessibilityValue(device.displayName)
        }
        .frame(width: 44, height: 44)
        .animation(.snappy, value: device)
    }
}

/// „Wiedergabe auf AirPods Pro“ unter der Lautstärke, wenn ein externes Gerät verbunden ist.
struct OutputDeviceCaption: View {
    let device: AudioOutputDevice

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: device.symbolName)
                .imageScale(.small)
            Text(device.displayName)
                .lineLimit(1)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white.opacity(0.7))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wiedergabe auf \(device.displayName)")
    }
}

/// „Lossless“-Kennzeichnung im Player; ein Tippen zeigt Format und Ausgabeweg.
struct AudioQualityBadge: View {
    let format: AudioFormatInfo
    @Environment(AudioRouteMonitor.self) private var route
    @State private var showsInfo = false

    var body: some View {
        Button {
            showsInfo = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "waveform")
                Text(format.badgeTitle)
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white.opacity(0.8))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(format.badgeTitle): \(format.summary)")
        .accessibilityHint("Zeigt Details zur Audioqualität")
        .popover(isPresented: $showsInfo) {
            AudioQualityDetails(format: format, device: route.current)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// Details zur Audioqualität und zum Ausgabeweg.
struct AudioQualityDetails: View {
    let format: AudioFormatInfo
    let device: AudioOutputDevice

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(format.badgeTitle, systemImage: "waveform")
                .font(.headline)
            Text(formatText)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Label(device.displayName, systemImage: device.symbolName)
                .font(.subheadline.weight(.semibold))
            Text(deviceText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 300, alignment: .leading)
    }

    private var formatText: String {
        var text = "Dieser Titel wird verlustfrei gestreamt (\(format.summary))"
        if format.channels > 2 {
            text += ", \(format.channels) Kanäle"
        }
        return text + ". Es gehen keine Details der Originalaufnahme verloren."
    }

    private var deviceText: String {
        switch device.losslessSupport {
        case .full:
            return device.isExternal
                ? "\(device.typeDescription) gibt den Titel verlustfrei wieder."
                : "Das iPhone gibt den Titel verlustfrei wieder."
        case .cdQuality:
            return "AirPlay überträgt in CD-Qualität (16 Bit/44,1 kHz) – Hi-Res-Titel werden dafür angepasst."
        case .lossy:
            return "Bluetooth überträgt Audio immer verlustbehaftet (AAC/SBC). Für echtes Lossless brauchst du kabelgebundene Kopfhörer oder einen USB-DAC."
        case .unknown:
            return "Die Qualität hängt vom angeschlossenen Gerät ab."
        }
    }
}

/// Lossless-Unterstützung eines Geräts als kurzer Text (Einstellungen).
extension AudioOutputDevice.LosslessSupport {
    var settingsText: String {
        switch self {
        case .full: return "Verlustfrei"
        case .cdQuality: return "CD-Qualität"
        case .lossy: return "Verlustbehaftet"
        case .unknown: return "Unbekannt"
        }
    }
}
