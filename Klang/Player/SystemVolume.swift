import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI

/// Lautstärke des Systems: liest den aktuellen Wert und setzt ihn über ein (unsichtbares)
/// `MPVolumeView` – der von Apple vorgesehene Weg, die Lautstärke aus einer App zu ändern.
@MainActor
@Observable
final class SystemVolume {
    private(set) var volume: Float
    let volumeView: MPVolumeView
    private var observation: NSKeyValueObservation?

    init() {
        volume = AVAudioSession.sharedInstance().outputVolume
        volumeView = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        volumeView.alpha = 0.011
        volumeView.isUserInteractionEnabled = false
        observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] session, _ in
            let value = session.outputVolume
            Task { @MainActor in
                self?.volume = value
            }
        }
    }

    private var slider: UISlider? {
        volumeView.subviews.compactMap { $0 as? UISlider }.first
    }

    func set(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        volume = clamped
        slider?.value = clamped
    }

    func refresh() {
        volume = AVAudioSession.sharedInstance().outputVolume
    }
}

/// Bettet das `MPVolumeView` unsichtbar ein (nötig, damit Lautstärkeänderungen wirken
/// und das System-HUD beim Drücken der Lautstärketasten im Player nicht erscheint).
struct HiddenVolumeView: UIViewRepresentable {
    let volume: SystemVolume

    func makeUIView(context: Context) -> MPVolumeView {
        volume.volumeView
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// AirPlay-/Bluetooth-Ausgabeauswahl.
struct AirPlayButton: UIViewRepresentable {
    var tint: UIColor = .white
    var activeTint: UIColor = .white

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.backgroundColor = .clear
        view.tintColor = tint
        view.activeTintColor = activeTint
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tint
        uiView.activeTintColor = activeTint
    }
}
