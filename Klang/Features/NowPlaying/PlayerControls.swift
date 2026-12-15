import SwiftUI
import KlangCore

/// Schieberegler im Stil des Players: dünner Balken, der beim Ziehen dicker wird
/// und am Rand elastisch nachgibt. Ziehen erfolgt relativ (kein Springen beim Antippen).
struct ElasticSlider: View {
    @Binding var value: Double
    var onEditingChanged: (Bool) -> Void = { _ in }
    var trackHeight: CGFloat = 7
    var activeTrackHeight: CGFloat = 13

    @State private var isDragging = false
    @State private var startValue: Double = 0
    @State private var overshoot: Double = 0

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let clamped = min(max(value, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.2))
                Capsule()
                    .fill(.white.opacity(isDragging ? 0.95 : 0.65))
                    .frame(width: width * clamped)
            }
            .frame(height: isDragging ? activeTrackHeight : trackHeight)
            .clipShape(Capsule())
            .scaleEffect(x: 1 + min(abs(overshoot) * 0.12, 0.05), y: 1, anchor: overshoot > 0 ? .leading : .trailing)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !isDragging {
                            isDragging = true
                            startValue = clamped
                            onEditingChanged(true)
                        }
                        let raw = startValue + Double(drag.translation.width / width)
                        overshoot = raw > 1 ? raw - 1 : (raw < 0 ? raw : 0)
                        value = min(max(raw, 0), 1)
                    }
                    .onEnded { _ in
                        isDragging = false
                        overshoot = 0
                        onEditingChanged(false)
                    }
            )
            .animation(.spring(response: 0.3, dampingFraction: 0.72), value: isDragging)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: overshoot)
        }
        .frame(height: 30)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: isDragging)
    }
}

/// Fortschrittsanzeige mit Spulen und Zeitangaben.
struct PlaybackScrubber: View {
    @Environment(PlaybackController.self) private var player
    @State private var scrubValue: Double = 0
    @State private var isScrubbing = false

    var body: some View {
        let shownProgress = isScrubbing ? scrubValue : player.progress
        let elapsed = shownProgress * player.duration
        VStack(spacing: 4) {
            ElasticSlider(
                value: Binding(get: { shownProgress }, set: { scrubValue = $0 }),
                onEditingChanged: { editing in
                    if editing {
                        scrubValue = player.progress
                        isScrubbing = true
                    } else {
                        player.seek(to: scrubValue * player.duration)
                        isScrubbing = false
                    }
                }
            )
            .disabled(!player.canSeek)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Wiedergabeposition")
            .accessibilityValue("\(KlangFormat.duration(elapsed)) von \(KlangFormat.duration(player.duration))")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: player.skip(by: 15)
                case .decrement: player.skip(by: -15)
                @unknown default: break
                }
            }

            HStack {
                Text(KlangFormat.duration(elapsed))
                    .accessibilityHidden(true)
                Spacer()
                if let mix = player.mixIndicator {
                    TransitionBadge(indicator: mix)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                } else if player.isBuffering {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                } else if let format = player.currentFormat, format.isLossless {
                    AudioQualityBadge(format: format)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
                Spacer()
                Text("-" + KlangFormat.duration(max(player.duration - elapsed, 0)))
                    .accessibilityHidden(true)
            }
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(.white.opacity(isScrubbing ? 0.9 : 0.55))
            .animation(.snappy, value: player.currentFormat)
            .animation(.snappy, value: player.mixIndicator)
        }
    }
}

/// „AutoMix“- bzw. „Überblenden“-Anzeige, solange ein Übergang läuft.
struct TransitionBadge: View {
    let indicator: PlaybackController.MixIndicator

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.triangle.merge")
            Text(indicator.title)
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(.white.opacity(0.14)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(indicator.isBeatMatched ? "\(indicator.title), im Takt" : indicator.title)
    }
}

/// „LIVE“-Anzeige für Radiosender.
struct LiveIndicator: View {
    @Environment(PlaybackController.self) private var player

    var body: some View {
        VStack(spacing: 10) {
            Capsule()
                .fill(.white.opacity(0.2))
                .frame(height: 7)
                .overlay(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.65))
                }
                .padding(.vertical, 11.5)
            HStack(spacing: 6) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 7, height: 7)
                    .opacity(player.isPlaying ? 1 : 0.4)
                Text("LIVE")
                    .font(.caption.weight(.bold))
                if let quality = player.currentStation?.qualityText {
                    Text("· \(quality)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                if player.isBuffering {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                }
            }
            .foregroundStyle(.white.opacity(0.85))
        }
    }
}

/// Zurück / Wiedergabe / Weiter.
struct TransportControls: View {
    @Environment(PlaybackController.self) private var player

    var body: some View {
        HStack(spacing: 0) {
            Spacer()
            TransportButton(symbol: "backward.fill", size: 30, label: player.isRadio ? "Vorheriger Sender" : "Zurück") {
                player.previous()
            }
            .disabled(!player.hasPrevious)
            Spacer()
            TransportButton(symbol: player.isPlaying ? "pause.fill" : "play.fill", size: 46, label: player.isPlaying ? "Pause" : "Wiedergeben") {
                player.togglePlayPause()
            }
            Spacer()
            TransportButton(symbol: "forward.fill", size: 30, label: player.isRadio ? "Nächster Sender" : "Weiter") {
                player.next()
            }
            .disabled(!player.hasNext)
            Spacer()
        }
        .foregroundStyle(.white)
    }
}

struct TransportButton: View {
    let symbol: String
    var size: CGFloat
    var label: String
    let action: () -> Void
    @State private var taps = 0
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .regular))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size * 1.9, height: size * 1.6)
                .contentShape(Rectangle())
        }
        .buttonStyle(TransportButtonStyle())
        .opacity(isEnabled ? 1 : 0.35)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .accessibilityLabel(label)
    }
}

struct TransportButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Circle()
                    .fill(.white.opacity(configuration.isPressed ? 0.14 : 0))
            }
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Lautstärkeregler mit Lautsprecher-Symbolen.
struct VolumeControl: View {
    let volume: SystemVolume

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
                .font(.caption)
            ElasticSlider(value: Binding(get: { Double(volume.volume) }, set: { volume.set(Float($0)) }))
            Image(systemName: "speaker.wave.3.fill")
                .font(.caption)
        }
        .foregroundStyle(.white.opacity(0.6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Lautstärke")
        .accessibilityValue("\(Int(volume.volume * 100)) %")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: volume.set(volume.volume + 0.0625)
            case .decrement: volume.set(volume.volume - 0.0625)
            @unknown default: break
            }
        }
        .onAppear { volume.refresh() }
    }
}

/// Runde Schaltfläche (Favorit, Mehr) im Player.
struct PlayerCircleButtonLabel: View {
    let symbol: String
    var isActive = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(Circle().fill(.white.opacity(isActive ? 0.3 : 0.16)))
            .contentTransition(.symbolEffect(.replace))
    }
}
