import SwiftUI
import KlangCore

/// Künstlerseite: großes Titelbild, Top-Songs, Veröffentlichungen, Playlists, ähnliche Künstler:innen und Biografie.
struct ArtistDetailView: View {
    private let initialArtist: Artist?
    private let artistID: String
    private let fallbackName: String

    init(artist: Artist) {
        initialArtist = artist
        artistID = artist.id
        fallbackName = artist.name
    }

    init(artistID: String, name: String) {
        initialArtist = nil
        self.artistID = artistID
        fallbackName = name
    }

    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library
    @Environment(ToastCenter.self) private var toasts

    @State private var state: LoadState<ArtistDetail> = .idle
    @State private var showsNavigationTitle = false
    @State private var showsBio = false

    private let heroHeight: CGFloat = 380

    private var artist: Artist? { state.value?.artist ?? initialArtist }
    private var name: String { artist?.name ?? fallbackName }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                switch state {
                case .loaded(let detail):
                    sections(detail)
                case .failed(let message):
                    ErrorStateView(message: message) {
                        await load(force: true)
                    }
                case .idle, .loading:
                    LoadingView()
                }
            }
            .padding(.bottom, 24)
        }
        .ignoresSafeArea(edges: .top)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > heroHeight - 110
        } action: { _, isPastHero in
            withAnimation(.easeInOut(duration: 0.2)) {
                showsNavigationTitle = isPastHero
            }
        }
        .navigationTitle(showsNavigationTitle ? name : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(showsNavigationTitle ? .automatic : .hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                toolbarButtons
            }
        }
        .sheet(isPresented: $showsBio) {
            NotesSheet(title: name, text: artist?.bio?.strippingHTML ?? "")
        }
        .task {
            await load()
        }
    }

    // MARK: - Titelbild

    private var hero: some View {
        GeometryReader { proxy in
            let overscroll = max(proxy.frame(in: .scrollView(axis: .vertical)).minY, 0)
            ZStack(alignment: .bottomLeading) {
                heroImage(width: proxy.size.width)
                    .frame(width: proxy.size.width, height: heroHeight + overscroll)
                    .clipped()

                LinearGradient(
                    colors: [.black.opacity(0), .black.opacity(0.08), .black.opacity(0.62)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)

                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name)
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                        if let caption = heroCaption {
                            Text(caption)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    Button {
                        playTopSongs(shuffle: false)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 50, height: 50)
                            .background(.tint, in: Circle())
                            .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                    }
                    .buttonStyle(.pressable)
                    .disabled(state.value?.topTracks.isEmpty ?? true)
                    .opacity((state.value?.topTracks.isEmpty ?? true) ? 0.5 : 1)
                    .accessibilityLabel("Top-Songs abspielen")
                }
                .padding(.horizontal, KlangMetrics.horizontalPadding)
                .padding(.bottom, 18)
            }
            .frame(width: proxy.size.width, height: heroHeight + overscroll)
            .offset(y: -overscroll)
        }
        .frame(height: heroHeight)
    }

    @ViewBuilder
    private func heroImage(width: CGFloat) -> some View {
        let url = artist?.artwork?.url(forPointSize: Double(width)) ?? artist?.coverImage
        if let url {
            ArtworkImage(url: url, pointSize: width, cornerRadius: 0, aspectRatio: nil, placeholderSymbol: "music.mic", placeholderSeed: name)
        } else {
            ZStack {
                KlangGradients.seeded(name)
                Image(systemName: "music.mic")
                    .font(.system(size: 96, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
    }

    private var heroCaption: String? {
        guard let artist else { return nil }
        var parts: [String] = []
        if let followers = artist.followerCount, followers > 0 {
            parts.append(KlangFormat.followers(followers))
        }
        if let location = artist.location, !location.isEmpty {
            parts.append(location)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - Symbolleiste

    private var toolbarButtons: some View {
        HStack(spacing: 6) {
            if let artist {
                let item = MusicItem.artist(artist)
                let isSaved = library.isSaved(item)
                Button {
                    let saved = library.toggleSaved(item)
                    toasts.show(saved ? "Zur Mediathek hinzugefügt" : "Aus der Mediathek entfernt", symbol: saved ? "star.fill" : "star.slash")
                } label: {
                    Image(systemName: isSaved ? "star.fill" : "star")
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(isSaved ? "Nicht mehr folgen" : "Folgen")

                Menu {
                    ItemMenuItems(item: item)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("Weitere Optionen")
            }
        }
        .foregroundStyle(showsNavigationTitle ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
    }

    // MARK: - Abschnitte

    @ViewBuilder
    private func sections(_ detail: ArtistDetail) -> some View {
        let origin = PlaybackOrigin.item(.artist(detail.artist))
        VStack(alignment: .leading, spacing: KlangMetrics.sectionSpacing) {
            HStack(spacing: 12) {
                Button {
                    playTopSongs(shuffle: true)
                } label: {
                    Label("Zufällig", systemImage: "shuffle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(FilledPillButtonStyle())
                .disabled(detail.topTracks.isEmpty)

                Button {
                    Task { await player.playStation(.artist(detail.artist)) }
                } label: {
                    Label("Sender", systemImage: "dot.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(FilledPillButtonStyle())
            }
            .padding(.horizontal, KlangMetrics.horizontalPadding)
            .padding(.top, 16)

            if let latest = detail.latestRelease {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Neueste Veröffentlichung")
                    LatestReleaseRow(track: latest, queue: detail.latestTracks, origin: origin)
                        .padding(.horizontal, KlangMetrics.horizontalPadding)
                }
            }

            if !detail.topTracks.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Top-Songs") {
                        router.open(.tracks(title: "Top-Songs: \(detail.artist.name)", tracks: detail.topTracks))
                    }
                    TrackGridShelf(tracks: detail.topTracks, origin: origin, title: detail.artist.name)
                }
            }

            let albums = detail.albums.filter { $0.kind != .single && $0.kind != .ep }
            let singles = detail.albums.filter { $0.kind == .single || $0.kind == .ep }

            if !albums.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Alben") {
                        router.open(.albums(title: "Alben: \(detail.artist.name)", albums: albums))
                    }
                    HorizontalShelf(items: albums) { album in
                        AlbumCard(album: album, showsArtist: false)
                    }
                }
            }

            if !singles.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Singles & EPs") {
                        router.open(.albums(title: "Singles & EPs: \(detail.artist.name)", albums: singles))
                    }
                    HorizontalShelf(items: singles) { album in
                        AlbumCard(album: album, showsArtist: false)
                    }
                }
            }

            let newTracks = detail.latestTracks.filter { $0.id != detail.latestRelease?.id }
            if !newTracks.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Neue Titel") {
                        router.open(.tracks(title: "Neue Titel: \(detail.artist.name)", tracks: detail.latestTracks))
                    }
                    HorizontalShelf(items: newTracks) { track in
                        TrackCard(track: track, queue: newTracks, origin: origin)
                    }
                }
            }

            if !detail.playlists.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Playlists") {
                        router.open(.playlists(title: "Playlists: \(detail.artist.name)", playlists: detail.playlists))
                    }
                    HorizontalShelf(items: detail.playlists) { playlist in
                        PlaylistCard(playlist: playlist)
                    }
                }
            }

            let inLibrary = library.libraryTracks(artist: detail.artist.name)
            if !inLibrary.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "In deiner Mediathek") {
                        router.open(.localArtist(name: detail.artist.name))
                    }
                    HorizontalShelf(items: Array(inLibrary.prefix(12))) { track in
                        TrackCard(track: track, queue: inLibrary, origin: origin)
                    }
                }
            }

            if !detail.related.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Ähnliche Künstler:innen") {
                        router.open(.artists(title: "Ähnlich wie \(detail.artist.name)", artists: detail.related))
                    }
                    HorizontalShelf(items: detail.related, itemWidth: 130) { other in
                        ArtistCard(artist: other)
                    }
                }
            }

            aboutSection(detail.artist)
        }
    }

    @ViewBuilder
    private func aboutSection(_ artist: Artist) -> some View {
        let bio = artist.bio?.strippingHTML.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let facts = aboutFacts(artist)
        if !bio.isEmpty || !facts.isEmpty || artist.permalink != nil {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Über \(artist.name)")
                VStack(alignment: .leading, spacing: 12) {
                    if !bio.isEmpty {
                        Button {
                            showsBio = true
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(bio)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(5)
                                    .multilineTextAlignment(.leading)
                                Text("Mehr")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.tint)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(facts) { fact in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(fact.title.uppercased())
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(fact.value)
                                .font(.subheadline)
                        }
                    }
                    if let permalink = artist.permalink {
                        Link(destination: permalink) {
                            Label("Auf \(artist.source.displayName) ansehen", systemImage: "arrow.up.right.square")
                                .font(.subheadline.weight(.medium))
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: KlangMetrics.largeCorner, style: .continuous))
                .padding(.horizontal, KlangMetrics.horizontalPadding)
            }
        }
    }

    private func aboutFacts(_ artist: Artist) -> [ArtistFact] {
        var facts: [ArtistFact] = []
        if let location = artist.location, !location.isEmpty {
            facts.append(ArtistFact(title: "Herkunft", value: location))
        }
        if let followers = artist.followerCount, followers > 0 {
            facts.append(ArtistFact(title: "Follower", value: KlangFormat.grouped(followers)))
        }
        if let count = artist.trackCount, count > 0 {
            facts.append(ArtistFact(title: "Titel", value: KlangFormat.grouped(count)))
        }
        facts.append(ArtistFact(title: "Quelle", value: artist.source.displayName))
        return facts
    }

    // MARK: - Aktionen

    private func playTopSongs(shuffle: Bool) {
        guard let detail = state.value, !detail.topTracks.isEmpty else { return }
        player.play(detail.topTracks, shuffle: shuffle, origin: .item(.artist(detail.artist)), title: detail.artist.name)
    }

    private func load(force: Bool = false) async {
        if state.value != nil && !force { return }
        if state.value == nil { state = .loading }
        let catalog = MusicCatalog.shared
        if let artist = initialArtist {
            state = await LoadState.run { try await catalog.artistDetail(for: artist) }
        } else {
            let id = artistID
            let name = fallbackName
            state = await LoadState.run { try await catalog.artistDetail(id: id, name: name) }
        }
    }
}

private struct ArtistFact: Identifiable {
    let title: String
    let value: String
    var id: String { title }
}

/// „Neueste Veröffentlichung“: Cover, Datum, Titel.
private struct LatestReleaseRow: View {
    let track: Track
    let queue: [Track]
    let origin: PlaybackOrigin

    @Environment(PlaybackController.self) private var player

    var body: some View {
        Button {
            let index = queue.firstIndex(where: { $0.id == track.id }) ?? 0
            player.play(queue.isEmpty ? [track] : queue, startingAt: index, origin: origin)
        } label: {
            HStack(spacing: 14) {
                ArtworkImage(url: track.artwork?.url(forPointSize: 110), pointSize: 110, cornerRadius: KlangMetrics.cardCorner, placeholderSeed: track.title)
                    .frame(width: 110, height: 110)
                VStack(alignment: .leading, spacing: 4) {
                    if let date = track.releaseDate {
                        Text(KlangFormat.longDate(date).uppercased())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Text(track.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(track.albumTitle ?? "Single")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if player.isCurrent(track) {
                        NowPlayingIndicator(isAnimating: player.isPlaying)
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .contextMenu {
            TrackMenuItems(track: track, context: .artist)
        } preview: {
            TrackPreview(track: track)
        }
    }
}
