import AVFoundation

/// Konfiguriert die Audio-Session für Musikwiedergabe im Hintergrund und meldet
/// Unterbrechungen (Anrufe, Siri, Wecker) sowie Kopfhörer-Wechsel.
@MainActor
final class AudioSessionController {
    enum Event {
        /// Unterbrechung begonnen (das System hat die Wiedergabe angehalten).
        case interruptionBegan
        /// Unterbrechung beendet; `shouldResume` = das System empfiehlt das Fortsetzen.
        case interruptionEnded(shouldResume: Bool)
        /// Kopfhörer/Lautsprecher wurde getrennt → Wiedergabe anhalten.
        case outputDeviceRemoved
        /// Neues Ausgabegerät verbunden (Bluetooth, Kabel, AirPlay).
        case outputDeviceAdded
        /// Mediendienste wurden neu gestartet → Session neu einrichten.
        case mediaServicesReset
    }

    var onEvent: ((Event) -> Void)?

    private var observers: [NSObjectProtocol] = []
    private var isConfigured = false

    init() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo
            let typeValue = info?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsValue = info?[AVAudioSessionInterruptionOptionKey] as? UInt
            MainActor.assumeIsolated {
                guard let typeValue, let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
                switch type {
                case .began:
                    self?.onEvent?(.interruptionBegan)
                case .ended:
                    let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue ?? 0)
                    self?.onEvent?(.interruptionEnded(shouldResume: options.contains(.shouldResume)))
                @unknown default:
                    break
                }
            }
        })

        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            let reasonValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                guard let reasonValue, let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else { return }
                if reason == .oldDeviceUnavailable {
                    self?.onEvent?(.outputDeviceRemoved)
                } else if reason == .newDeviceAvailable {
                    self?.onEvent?(.outputDeviceAdded)
                }
            }
        })

        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: session,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isConfigured = false
                self?.configure()
                self?.onEvent?(.mediaServicesReset)
            }
        })
    }

    /// Kategorie „Wiedergabe“: Musik läuft im Hintergrund und bei Stummschaltung weiter.
    func configure() {
        guard !isConfigured else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
            isConfigured = true
        } catch {
            do {
                try session.setCategory(.playback, mode: .default)
                isConfigured = true
            } catch {
                print("Klang: Audio-Session konnte nicht eingerichtet werden: \(error)")
            }
        }
    }

    func activate() {
        configure()
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("Klang: Audio-Session konnte nicht aktiviert werden: \(error)")
        }
    }

    /// Gibt die Audiowiedergabe frei, z. B. wenn die Musik-App von Apple einen Apple-Music-Titel übernimmt.
    func deactivate() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        } catch {
            print("Klang: Audio-Session konnte nicht freigegeben werden: \(error)")
        }
    }

    /// Bevorzugte Abtastrate passend zum Titel (z. B. 44,1 kHz für CD-Qualität oder 96 kHz an einem USB-DAC),
    /// damit iOS nicht unnötig umrechnet. Das System entscheidet, ob die Hardware sie unterstützt.
    func preferSampleRate(_ rate: Double) {
        guard rate >= 8_000 else { return }
        let session = AVAudioSession.sharedInstance()
        guard abs(session.preferredSampleRate - rate) > 1 else { return }
        do {
            try session.setPreferredSampleRate(rate)
        } catch {
            print("Klang: Abtastrate \(rate) Hz nicht möglich: \(error)")
        }
    }

    /// Tatsächliche Abtastrate der Ausgabe.
    var outputSampleRate: Double {
        AVAudioSession.sharedInstance().sampleRate
    }

    /// Aktuelle Lautstärke des Systems (0…1).
    var outputVolume: Float {
        AVAudioSession.sharedInstance().outputVolume
    }

    /// Name des aktuellen Ausgabegeräts (z. B. „AirPods“ oder „iPhone“).
    var currentOutputName: String? {
        AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName
    }

    /// Läuft die Ausgabe gerade über AirPlay? (Dort spielt Klang Titel lückenlos statt überblendet,
    /// weil AirPlay-Empfänger nur einen gepufferten Strom gleichzeitig zuverlässig wiedergeben.)
    var isUsingAirPlay: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }

    /// Ist ein externes Gerät (Kopfhörer, Bluetooth, AirPlay) verbunden?
    var isUsingExternalOutput: Bool {
        guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType else { return false }
        return port != .builtInSpeaker && port != .builtInReceiver
    }
}
