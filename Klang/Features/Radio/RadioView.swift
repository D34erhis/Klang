import SwiftUI
import KlangCore

/// Stichwort für Radio-Kategorien (radio-browser.info-Tags).
struct RadioTag: Identifiable, Hashable {
    let tag: String
    let title: String
    let symbol: String
    var id: String { tag }

    static let curated: [RadioTag] = [
        RadioTag(tag: "pop", title: "Pop", symbol: "star.fill"),
        RadioTag(tag: "rock", title: "Rock", symbol: "guitars.fill"),
        RadioTag(tag: "news", title: "Nachrichten", symbol: "newspaper.fill"),
        RadioTag(tag: "electronic", title: "Elektronisch", symbol: "waveform"),
        RadioTag(tag: "jazz", title: "Jazz", symbol: "music.quarternote.3"),
        RadioTag(tag: "classical", title: "Klassik", symbol: "pianokeys"),
        RadioTag(tag: "hiphop", title: "Hip-Hop", symbol: "music.mic"),
        RadioTag(tag: "chillout", title: "Chillout", symbol: "moon.stars.fill"),
        RadioTag(tag: "80s", title: "80er", symbol: "opticaldisc.fill"),
        RadioTag(tag: "90s", title: "90er", symbol: "headphones"),
        RadioTag(tag: "oldies", title: "Oldies", symbol: "radio.fill"),
        RadioTag(tag: "schlager", title: "Schlager", symbol: "heart.fill"),
        RadioTag(tag: "talk", title: "Talk", symbol: "bubble.left.and.bubble.right.fill"),
        RadioTag(tag: "dance", title: "Dance", symbol: "figure.dance"),
        RadioTag(tag: "techno", title: "Techno", symbol: "metronome.fill"),
        RadioTag(tag: "metal", title: "Metal", symbol: "bolt.horizontal.fill"),
        RadioTag(tag: "country", title: "Country", symbol: "sun.horizon.fill"),
        RadioTag(tag: "reggae", title: "Reggae", symbol: "sun.max.fill"),
        RadioTag(tag: "ambient", title: "Ambient", symbol: "cloud.fill"),
        RadioTag(tag: "lounge", title: "Lounge", symbol: "sofa.fill"),
        RadioTag(tag: "sports", title: "Sport", symbol: "sportscourt.fill"),
        RadioTag(tag: "kids", title: "Kinder", symbol: "teddybear.fill")
    ]
}

/// Daten für den Radio-Tab.
@MainActor
@Observable
final class RadioModel {
    var nearby: LoadState<[RadioStation]> = .idle
    var worldwide: LoadState<[RadioStation]> = .idle
    var trending: LoadState<[RadioStation]> = .idle

    @ObservationIgnored private var nearbyCountry: String?

    private var catalog: MusicCatalog { .shared }

    func loadNearby(countryCode: String, force: Bool = false) async {
        let changed = nearbyCountry != countryCode
        if !force && !changed && nearby.value != nil { return }
        if nearby.value == nil || changed { nearby = .loading }
        let catalog = self.catalog
        let result = await LoadState.run { try await catalog.topStations(countryCode: countryCode, limit: 40) }
        guard !Task.isCancelled else { return }
        if case .failed = result, nearby.value != nil, !changed { return }
        nearby = result
        if result.value != nil { nearbyCountry = countryCode }
    }

    func loadWorldwide(force: Bool = false) async {
        if worldwide.value != nil && !force { return }
        if worldwide.value == nil { worldwide = .loading }
        let catalog = self.catalog
        let result = await LoadState.run { try await catalog.popularStationsWorldwide(limit: 30) }
        guard !Task.isCancelled else { return }
        if case .failed = result, worldwide.value != nil { return }
        worldwide = result
    }

    func loadTrending(force: Bool = false) async {
        if trending.value != nil && !force { return }
        if trending.value == nil { trending = .loading }
        let catalog = self.catalog
        let result = await LoadState.run { try await catalog.trendingStations(limit: 30) }
        guard !Task.isCancelled else { return }
        if case .failed = result, trending.value != nil { return }
        trending = result
    }
}

/// Tab „Radio“: Klang-Sender, Lieblingssender, Sender in deiner Nähe, weltweit und nach Genre.
struct RadioView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(NetworkMonitor.self) private var network

    @State private var model = RadioModel()

    private var radioEnabled: Bool { settings.isEnabled(.radioBrowser) }
    private var countryName: String { AppSettings.countryName(for: settings.radioCountryCode) }

    var body: some View {
        @Bindable var settings = settings
        let _ = library.revision
        ScrollView {
            LazyVStack(alignment: .leading, spacing: KlangMetrics.sectionSpacing) {
                if !network.isOnline {
                    OfflineBanner()
                }

                featuredStations

                if radioEnabled {
                    favoritesSection
                    recentStationsSection

                    ShelfSection(title: "Beliebt in \(countryName)", state: model.nearby, isEmpty: { $0.isEmpty }, seeAll: { stations in
                        router.open(.stations(title: "Beliebt in \(countryName)", stations: stations))
                    }, placeholderHeight: 300) { stations in
                        StationListPreview(stations: stations)
                    }
                    .task(id: settings.radioCountryCode) {
                        await model.loadNearby(countryCode: settings.radioCountryCode)
                    }

                    ShelfSection(title: "Gerade angesagt", subtitle: "Was weltweit gerade gehört wird", state: model.trending, isEmpty: { $0.isEmpty }, seeAll: { stations in
                        router.open(.stations(title: "Gerade angesagt", stations: stations))
                    }, placeholderHeight: 190) { stations in
                        HorizontalShelf(items: stations, itemWidth: 140) { station in
                            StationCard(station: station, context: stations)
                        }
                    }
                    .task { await model.loadTrending() }

                    ShelfSection(title: "Weltweit beliebt", state: model.worldwide, isEmpty: { $0.isEmpty }, seeAll: { stations in
                        router.open(.stations(title: "Weltweit beliebt", stations: stations))
                    }, placeholderHeight: 190) { stations in
                        HorizontalShelf(items: stations, itemWidth: 140) { station in
                            StationCard(station: station, context: stations)
                        }
                    }
                    .task { await model.loadWorldwide() }

                    tagGrid

                    Text("Senderverzeichnis: radio-browser.info (Community-Datenbank). Streams werden direkt von den Sendern geladen.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, KlangMetrics.horizontalPadding)
                } else {
                    ContentUnavailableView {
                        Label("Internetradio ist ausgeschaltet", systemImage: "antenna.radiowaves.left.and.right.slash")
                    } description: {
                        Text("Aktiviere „Radio Browser“ in den Einstellungen, um Tausende Live-Sender zu hören.")
                    } actions: {
                        Button("Einstellungen öffnen") {
                            router.present(.settings)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                    }
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .navigationTitle("Radio")
        .toolbar {
            if radioEnabled {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Land", selection: $settings.radioCountryCode) {
                            ForEach(AppSettings.radioCountries, id: \.code) { country in
                                Text(country.name).tag(country.code)
                            }
                        }
                    } label: {
                        Label(countryName, systemImage: "globe.europe.africa")
                    }
                    .accessibilityLabel("Land für Sender: \(countryName)")
                }
            }
        }
        .refreshable { [settings] in
            await MusicCatalog.shared.clearCaches()
            async let nearby: Void = model.loadNearby(countryCode: settings.radioCountryCode, force: true)
            async let trending: Void = model.loadTrending(force: true)
            async let worldwide: Void = model.loadWorldwide(force: true)
            _ = await (nearby, trending, worldwide)
        }
    }

    // MARK: - Klang-Sender

    /// Große Sender oben (wie die Sender-Karten am Anfang des Radio-Tabs in Apple Music).
    /// Lieblingsgenre aus dem Hörverlauf (nur auf dem Gerät berechnet).
    private var favoriteGenre: Genre? {
        library.listeningProfile().topGenres.compactMap { Genre.matching($0) }.first { $0.audiusGenre != nil }
    }

    private var heroSeeds: [StationSeed] {
        var seeds: [StationSeed] = [.trending]
        let profile = library.listeningProfile()
        if let genre = favoriteGenre {
            seeds.append(.genre(genre))
        }
        if let artist = profile.topArtists.first(where: { MusicCatalog.shared.canOpen(id: $0.id) }),
           let id = artist.id, let parsed = MusicCatalog.parseID(id) {
            seeds.append(.artist(Artist(source: parsed.source, sourceID: parsed.sourceID, name: artist.name)))
        }
        for genre in Genre.all.prefix(6) where seeds.count < 5 {
            let seed = StationSeed.genre(genre)
            if !seeds.contains(seed) {
                seeds.append(seed)
            }
        }
        return seeds
    }

    private func heroCaption(for seed: StationSeed) -> String {
        switch seed {
        case .trending: return "Klang Sender"
        case .genre(let genre): return genre == favoriteGenre ? "Dein Lieblingsgenre" : "Genre-Sender"
        case .artist: return "Sender für dich"
        case .mood: return "Stimmung"
        case .track: return "Sender für dich"
        }
    }

    @ViewBuilder
    private var featuredStations: some View {
        if settings.isEnabled(.audius) && network.isOnline {
            let heroes = heroSeeds
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: KlangMetrics.shelfSpacing) {
                    ForEach(heroes.map(IdentifiedSeed.init)) { item in
                        StationHeroCard(seed: item.seed, caption: heroCaption(for: item.seed))
                            .containerRelativeFrame(.horizontal) { length, _ in
                                length - KlangMetrics.horizontalPadding * 2
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, KlangMetrics.horizontalPadding, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)

            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Sender nach Stimmung")
                HorizontalShelf(items: Mood.all.prefix(8).map { IdentifiedSeed(seed: .mood($0)) }) { item in
                    StationSeedCard(seed: item.seed)
                }
            }
        }
    }

    // MARK: - Lieblings- und zuletzt gehörte Sender

    @ViewBuilder
    private var favoritesSection: some View {
        let stations = library.favoriteStations()
        if !stations.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Lieblingssender") {
                    router.open(.stations(title: "Lieblingssender", stations: stations))
                }
                HorizontalShelf(items: stations, itemWidth: 140) { station in
                    StationCard(station: station, context: stations)
                }
            }
        }
    }

    @ViewBuilder
    private var recentStationsSection: some View {
        let stations: [RadioStation] = library.recentOrigins(limit: 40).compactMap { origin in
            if case .item(.station(let station)) = origin { return station }
            return nil
        }
        if !stations.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Zuletzt gehört")
                HorizontalShelf(items: stations, itemWidth: 140) { station in
                    StationCard(station: station, context: stations)
                }
            }
        }
    }

    // MARK: - Kategorien

    private var tagGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Sender nach Kategorie")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(RadioTag.curated) { tag in
                    Button {
                        router.open(.radioTag(tag: tag.tag, title: "\(tag.title) Radio"))
                    } label: {
                        HStack(spacing: 6) {
                            Text(tag.title)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 50)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                }
            }
            .padding(.horizontal, KlangMetrics.horizontalPadding)
        }
    }
}

/// Die ersten Sender einer Liste als Zeilen (mit „Alle anzeigen“ in der Überschrift).
struct StationListPreview: View {
    let stations: [RadioStation]
    var limit = 6

    var body: some View {
        VStack(spacing: 0) {
            let visible = Array(stations.prefix(limit))
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, station in
                StationRow(station: station, context: stations)
                    .padding(.vertical, 6)
                if index < visible.count - 1 {
                    Divider()
                        .padding(.leading, 64)
                }
            }
        }
        .padding(.horizontal, KlangMetrics.horizontalPadding)
    }
}
