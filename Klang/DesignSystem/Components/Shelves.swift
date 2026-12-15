import SwiftUI
import KlangCore

/// Horizontal scrollende Reihe mit einrastenden Karten.
struct HorizontalShelf<Item: Identifiable, Content: View>: View {
    let items: [Item]
    var itemWidth: CGFloat = KlangMetrics.cardWidth
    var spacing: CGFloat = KlangMetrics.shelfSpacing
    @ViewBuilder var content: (Item) -> Content

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: spacing) {
                ForEach(items) { item in
                    content(item)
                        .frame(width: itemWidth)
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, KlangMetrics.horizontalPadding, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
    }
}

/// Seitenweise blätterbare Songliste (vier Zeilen pro Spalte), wie „Top-Songs“.
struct TrackGridShelf: View {
    let tracks: [Track]
    var rows = 4
    var origin: PlaybackOrigin? = nil
    var title: String? = nil
    /// Chart-Platz neben dem Cover anzeigen.
    var showsRank = false

    @Environment(PlaybackController.self) private var player

    private var columns: [[Track]] {
        stride(from: 0, to: tracks.count, by: rows).map { start in
            Array(tracks[start..<min(start + rows, tracks.count)])
        }
    }

    var body: some View {
        let columns = self.columns
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: KlangMetrics.shelfSpacing) {
                ForEach(columns.indices, id: \.self) { columnIndex in
                    VStack(spacing: 0) {
                        ForEach(Array(columns[columnIndex].enumerated()), id: \.offset) { rowIndex, track in
                            let index = columnIndex * rows + rowIndex
                            TrackRow(track: track, leading: showsRank ? .rankedArtwork(index + 1) : .artwork) {
                                player.play(tracks, startingAt: index, origin: origin, title: title)
                            }
                            .padding(.vertical, 4)
                            if rowIndex < columns[columnIndex].count - 1 {
                                Divider()
                                    .padding(.leading, showsRank ? 90 : 60)
                            }
                        }
                    }
                    .containerRelativeFrame(.horizontal) { length, _ in
                        length * 0.88
                    }
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, KlangMetrics.horizontalPadding, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
    }
}

/// Abschnitt mit Titel, Ladezustand und Inhalt.
struct ShelfSection<Value, Content: View>: View {
    let title: String
    var subtitle: String? = nil
    let state: LoadState<Value>
    var isEmpty: (Value) -> Bool = { _ in false }
    var seeAll: ((Value) -> Void)? = nil
    var circularPlaceholder = false
    var placeholderHeight: CGFloat = 210
    @ViewBuilder var content: (Value) -> Content

    var body: some View {
        switch state {
        case .idle, .loading:
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: title, subtitle: subtitle)
                ShelfPlaceholder(height: placeholderHeight, circular: circularPlaceholder)
            }
        case .failed:
            EmptyView()
        case .loaded(let value):
            if !isEmpty(value) {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: title, subtitle: subtitle, action: seeAll.map { action in { action(value) } })
                    content(value)
                }
            }
        }
    }
}

/// Raster mit zwei oder mehr Spalten für Karten.
struct CardGrid<Item: Identifiable, Content: View>: View {
    let items: [Item]
    var minimumWidth: CGFloat = 150
    var spacing: CGFloat = 16
    @ViewBuilder var content: (Item) -> Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumWidth), spacing: spacing, alignment: .top)], alignment: .leading, spacing: 20) {
            ForEach(items) { item in
                content(item)
            }
        }
        .padding(.horizontal, KlangMetrics.horizontalPadding)
    }
}
