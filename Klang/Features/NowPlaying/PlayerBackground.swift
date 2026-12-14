import SwiftUI

/// Animierter Farbverlauf aus den Cover-Farben (MeshGradient).
/// Bei „Bewegung reduzieren“ oder ausgeschalteter Animation statischer Verlauf.
struct PlayerBackground: View {
    let palette: ArtworkPalette
    var animated: Bool

    var body: some View {
        ZStack {
            if animated {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                    let time = context.date.timeIntervalSinceReferenceDate
                    MeshGradient(width: 3, height: 3, points: Self.points(at: time), colors: meshColors)
                }
            } else {
                MeshGradient(width: 3, height: 3, points: Self.points(at: 0), colors: meshColors)
            }
            LinearGradient(
                colors: [.black.opacity(0.05), .black.opacity(0.28)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .animation(.easeInOut(duration: 0.9), value: palette)
        .accessibilityHidden(true)
    }

    private var meshColors: [Color] {
        let colors = palette.swiftUIColors
        guard colors.count >= 4 else { return Array(repeating: Color(white: 0.15), count: 9) }
        return [
            colors[0], colors[1], colors[0],
            colors[2], colors[3], colors[1],
            colors[1], colors[2], colors[3]
        ]
    }

    static func points(at time: TimeInterval) -> [SIMD2<Float>] {
        func wobble(_ speed: Double, _ phase: Double, _ amount: Double) -> Float {
            Float(sin(time * speed + phase) * amount)
        }
        return [
            SIMD2(0, 0), SIMD2(0.5 + wobble(0.32, 0, 0.14), 0), SIMD2(1, 0),
            SIMD2(0, 0.5 + wobble(0.27, 1.2, 0.12)),
            SIMD2(0.5 + wobble(0.36, 2.1, 0.17), 0.5 + wobble(0.29, 3.3, 0.17)),
            SIMD2(1, 0.5 + wobble(0.24, 4.4, 0.12)),
            SIMD2(0, 1), SIMD2(0.5 + wobble(0.3, 5.1, 0.14), 1), SIMD2(1, 1)
        ]
    }
}
