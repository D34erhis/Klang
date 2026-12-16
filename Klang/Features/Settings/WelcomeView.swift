import SwiftUI
import KlangCore

/// Einführung beim ersten Start.
struct WelcomeView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var appeared = false

    private struct Feature: Identifiable {
        let symbol: String
        let title: String
        let text: String
        var id: String { title }
    }

    private let features: [Feature] = [
        Feature(symbol: "music.note.house.fill", title: "Freie Musik ohne Abo", text: "Hunderttausende Titel von Audius, Jamendo, dem Internet Archive und Openverse – kostenlos und legal."),
        Feature(symbol: "music.quarternote.3", title: "Apple Music mit deinem Abo", text: "Alben großer Labels, z. B. alle Alben von Kanye West. Abgespielt über die Musik-App von Apple."),
        Feature(symbol: "dot.radiowaves.left.and.right", title: "Tausende Radiosender", text: "Live-Radio aus aller Welt und endlose Sender nach Genre und Stimmung."),
        Feature(symbol: "square.stack.fill", title: "Deine Mediathek", text: "Playlists, Lieblingssongs, automatische Mixe und eigene Musikdateien an einem Ort."),
        Feature(symbol: "arrow.down.circle.fill", title: "Offline hören", text: "Lade frei lizenzierte Titel herunter und höre sie ohne Internet."),
        Feature(symbol: "hand.raised.fill", title: "Privat", text: "Kein Konto, keine Werbung, kein Tracking – deine Daten bleiben auf dem iPhone.")
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 28) {
                    KlangLogo()
                        .frame(width: 96, height: 96)
                        .scaleEffect(appeared ? 1 : 0.6)
                        .opacity(appeared ? 1 : 0)
                        .padding(.top, 48)

                    VStack(spacing: 8) {
                        Text("Willkommen bei Music")
                            .font(.largeTitle.weight(.bold))
                            .multilineTextAlignment(.center)
                        Text("Musik hören, entdecken und sammeln.")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(Array(features.enumerated()), id: \.element.id) { index, feature in
                            HStack(alignment: .top, spacing: 16) {
                                Image(systemName: feature.symbol)
                                    .font(.title2)
                                    .foregroundStyle(.tint)
                                    .frame(width: 36)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(feature.title)
                                        .font(.headline)
                                    Text(feature.text)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 16)
                            .animation(.spring(response: 0.55, dampingFraction: 0.85).delay(0.1 + Double(index) * 0.06), value: appeared)
                        }
                    }
                    .padding(.horizontal, 32)
                }
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
            // Weicher Übergang zum Knopf statt einer harten Kante – zeigt zugleich, dass es weitergeht.
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 32)
                }
            }

            VStack(spacing: 12) {
                Button {
                    settings.didShowWelcome = true
                    dismiss()
                } label: {
                    Text("Los geht’s")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(.tint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.pressable)
                Text("Freie Inhalte stammen von unabhängigen Künstler:innen und offenen Archiven, Apple-Music-Titel laufen nur mit deinem eigenen Abo. Lizenzen findest du bei jedem Titel.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
            .padding(.top, 8)
        }
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.75)) {
                appeared = true
            }
        }
    }
}

/// App-Logo: dasselbe Bild wie das App-Icon (Note auf türkis-blauem Verlauf).
struct KlangLogo: View {
    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let shape = RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
            Image("BrandIcon")
                .resizable()
                .interpolation(.high)
                .frame(width: side, height: side)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.14), radius: side * 0.06, y: side * 0.03)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
