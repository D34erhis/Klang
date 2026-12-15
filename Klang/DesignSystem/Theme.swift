import SwiftUI
import KlangCore

extension Color {
    /// Farbe aus Hex-String („#FF2E5B“, „FF2E5B“, „#F25“ oder mit Alpha „#FF2E5BCC“).
    init(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        if cleaned.count == 3 {
            cleaned = cleaned.map { "\($0)\($0)" }.joined()
        }
        let value = UInt64(cleaned, radix: 16) ?? 0
        let red, green, blue, alpha: Double
        if cleaned.count == 8 {
            red = Double((value >> 24) & 0xFF) / 255
            green = Double((value >> 16) & 0xFF) / 255
            blue = Double((value >> 8) & 0xFF) / 255
            alpha = Double(value & 0xFF) / 255
        } else {
            red = Double((value >> 16) & 0xFF) / 255
            green = Double((value >> 8) & 0xFF) / 255
            blue = Double(value & 0xFF) / 255
            alpha = 1
        }
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

/// Maße und Farben des Klang-Designsystems (orientiert an den iOS-Musik-Konventionen).
enum KlangMetrics {
    /// Seitenrand von Inhalten.
    static let horizontalPadding: CGFloat = 20
    /// Abstand zwischen Karten in einer Leiste.
    static let shelfSpacing: CGFloat = 12
    /// Vertikaler Abstand zwischen Abschnitten.
    static let sectionSpacing: CGFloat = 30
    /// Eckenradius kleiner Cover (Listen).
    static let smallCorner: CGFloat = 5
    /// Eckenradius von Karten-Covern.
    static let cardCorner: CGFloat = 8
    /// Eckenradius großer Cover (Player, Detailseiten).
    static let largeCorner: CGFloat = 12
    /// Breite einer Standard-Albumkarte.
    static let cardWidth: CGFloat = 160
    /// Höhe der Mini-Player-Leiste.
    static let miniPlayerHeight: CGFloat = 60
}

/// Farbverläufe der Marke (App-Logo). Inhalte bekommen ihre Farben aus echten Covern.
enum KlangGradients {
    static func linear(_ start: String, _ end: String) -> LinearGradient {
        LinearGradient(colors: [Color(hex: start), Color(hex: end)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Glas-Effekt (iOS 26 „Liquid Glass“, sonst Material)

struct GlassBackground<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(interactive ? Glass.regular.interactive() : Glass.regular, in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
        #else
        content.background(.ultraThinMaterial, in: shape)
        #endif
    }
}

extension View {
    /// Glas-Hintergrund: Liquid Glass ab iOS 26, darunter Blur-Material.
    func klangGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(GlassBackground(shape: shape, interactive: interactive))
    }

    /// Standard-Seitenrand.
    func klangHorizontalPadding() -> some View {
        padding(.horizontal, KlangMetrics.horizontalPadding)
    }
}

/// Button-Stil mit dezentem Eindrück-Effekt (wie Karten in Apple-Apps).
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}
