import SwiftUI
import KlangCore

/// Cover-Bild mit Cache, sanftem Einblenden und Platzhalter.
/// Die Größe wird vom Aufrufer bestimmt; standardmäßig quadratisch.
struct ArtworkImage: View {
    let url: URL?
    var pointSize: CGFloat = 200
    var cornerRadius: CGFloat = KlangMetrics.cardCorner
    var aspectRatio: CGFloat? = 1
    var placeholderSymbol: String = "music.note"
    var placeholderSeed: String = ""
    var isCircular: Bool = false

    @State private var image: UIImage?

    init(
        url: URL?,
        pointSize: CGFloat = 200,
        cornerRadius: CGFloat = KlangMetrics.cardCorner,
        aspectRatio: CGFloat? = 1,
        placeholderSymbol: String = "music.note",
        placeholderSeed: String = "",
        isCircular: Bool = false
    ) {
        self.url = url
        self.pointSize = pointSize
        self.cornerRadius = cornerRadius
        self.aspectRatio = aspectRatio
        self.placeholderSymbol = placeholderSymbol
        self.placeholderSeed = placeholderSeed
        self.isCircular = isCircular
        _image = State(initialValue: url.flatMap { ImagePipeline.shared.cachedImage(for: $0, pointSize: pointSize) })
    }

    var body: some View {
        content
            .modifier(OptionalAspectRatio(ratio: aspectRatio))
            .task(id: url) {
                await load()
            }
    }

    @ViewBuilder
    private var content: some View {
        if isCircular {
            base
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        } else {
            base
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
        }
    }

    private var base: some View {
        Color.clear
            .overlay {
                ArtworkPlaceholder(symbol: placeholderSymbol, seed: placeholderSeed.isEmpty ? (url?.absoluteString ?? "") : placeholderSeed)
                    .opacity(image == nil ? 1 : 0)
            }
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipped()
    }

    private func load() async {
        guard let url else {
            image = nil
            return
        }
        if let cached = ImagePipeline.shared.cachedImage(for: url, pointSize: pointSize) {
            image = cached
            return
        }
        let loaded = await ImagePipeline.shared.image(for: url, pointSize: pointSize)
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.25)) {
            image = loaded
        }
    }
}

private struct OptionalAspectRatio: ViewModifier {
    let ratio: CGFloat?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let ratio {
            content.aspectRatio(ratio, contentMode: .fit)
        } else {
            content
        }
    }
}

/// Platzhalter mit Farbverlauf und Symbol.
struct ArtworkPlaceholder: View {
    var symbol: String = "music.note"
    var seed: String = ""

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                KlangGradients.seeded(seed)
                    .opacity(0.55)
                Rectangle().fill(.ultraThinMaterial).opacity(0.4)
                Image(systemName: symbol)
                    .font(.system(size: max(min(proxy.size.width, proxy.size.height) * 0.34, 10), weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
    }
}

/// Generiertes Cover für automatische Mixe (Farbverlauf mit großem Titel).
struct MixArtwork: View {
    let title: String
    var subtitle: String = "Klang"
    let gradient: LinearGradient
    var symbol: String = "sparkles"
    var cornerRadius: CGFloat = KlangMetrics.cardCorner

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack(alignment: .bottomLeading) {
                gradient
                Image(systemName: symbol)
                    .font(.system(size: side * 0.55, weight: .bold))
                    .foregroundStyle(.white.opacity(0.18))
                    .rotationEffect(.degrees(-12))
                    .offset(x: side * 0.32, y: -side * 0.38)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                VStack(alignment: .leading, spacing: side * 0.02) {
                    Text(subtitle.uppercased())
                        .font(.system(size: max(side * 0.065, 7), weight: .bold))
                        .tracking(1)
                        .foregroundStyle(.white.opacity(0.85))
                    Text(title)
                        .font(.system(size: max(side * 0.13, 10), weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                }
                .padding(side * 0.08)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
