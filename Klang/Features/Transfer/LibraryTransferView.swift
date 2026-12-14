import SwiftUI
import UIKit
import UniformTypeIdentifiers
import KlangCore

// MARK: - Darstellung der Dienste

extension TransferService {
    var symbolName: String {
        switch self {
        case .spotify: return "music.note"
        case .youtubeMusic: return "play.rectangle.fill"
        case .soundcloud: return "cloud.fill"
        case .file: return "doc.on.doc.fill"
        }
    }

    var tint: Color {
        switch self {
        case .spotify: return Color(hex: "#1DB954")
        case .youtubeMusic: return Color(hex: "#FF0033")
        case .soundcloud: return Color(hex: "#FF5500")
        case .file: return Color(hex: "#8E8E93")
        }
    }

    var subtitle: String {
        switch self {
        case .spotify: return "Konto verbinden, Datenexport oder CSV"
        case .youtubeMusic: return "Google Takeout oder Links"
        case .soundcloud: return "Links oder CSV-Export"
        case .file: return "CSV, M3U, Textlisten und ZIP-Archive"
        }
    }
}

extension TransferPlaylist {
    var symbolName: String {
        switch kind {
        case .likedSongs: return "star.fill"
        case .library: return "square.stack.fill"
        case .playlist: return name.hasPrefix("Meistgehört") ? "chart.bar.fill" : "music.note.list"
        }
    }
}

extension TransferPlaylistResult {
    var symbolName: String {
        switch kind {
        case .likedSongs: return "star.fill"
        case .library: return "square.stack.fill"
        case .playlist: return name.hasPrefix("Meistgehört") ? "chart.bar.fill" : "music.note.list"
        }
    }

    /// Was mit den gefundenen Titeln passiert ist.
    var outcomeText: String {
        if matchedCount == 0 { return "Keine Titel gefunden" }
        switch kind {
        case .likedSongs: return "Als Lieblingssongs markiert"
        case .library: return "Zur Mediathek hinzugefügt"
        case .playlist: return createdPlaylistID != nil ? "Als Playlist angelegt" : "Playlist nicht angelegt"
        }
    }
}

/// Quadratisches Symbol mit Farbverlauf (Dienst bzw. Listentyp).
struct TransferIconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 44

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(tint.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

/// Nummerierter Schritt einer Anleitung.
struct GuideStep: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.tint))
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Sheet

/// Mediathek aus Spotify, YouTube Music, SoundCloud oder Dateien übertragen.
struct LibraryTransferView: View {
    @Environment(LibraryTransferModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            Group {
                switch model.step {
                case .start:
                    TransferStartView()
                case .review:
                    TransferReviewView()
                case .working:
                    TransferProgressView()
                case .done:
                    if let report = model.report {
                        TransferReportView(report: report, isCurrent: true)
                    } else {
                        TransferStartView()
                    }
                }
            }
            .navigationDestination(for: TransferRoute.self) { route in
                destination(for: route)
            }
        }
        .onAppear {
            model.isSheetVisible = true
            model.loadReportsIfNeeded()
        }
        .onDisappear {
            model.isSheetVisible = false
            model.close()
        }
        .alert(
            model.notice?.title ?? "",
            isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } }),
            presenting: model.notice
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { notice in
            Text(notice.message)
        }
    }

    @ViewBuilder
    private func destination(for route: TransferRoute) -> some View {
        switch route {
        case .services:
            TransferServicesListView()
        case .service(let service):
            TransferServiceView(service: service)
        case .spotify:
            SpotifyConnectView()
        case .paste(let service):
            TransferPasteView(service: service)
        case .report(let date):
            if let report = model.report(for: date) {
                TransferReportView(report: report, isCurrent: false)
            } else {
                ContentUnavailableView("Bericht nicht gefunden", systemImage: "doc.questionmark")
            }
        case .result(let date, let resultID):
            if let result = model.report(for: date)?.results.first(where: { $0.id == resultID }) {
                TransferResultView(result: result)
            } else {
                ContentUnavailableView("Liste nicht gefunden", systemImage: "music.note.list")
            }
        case .entries(let playlistID):
            if let playlist = model.prepared.playlists.first(where: { $0.id == playlistID }) {
                TransferEntriesView(playlist: playlist)
            } else {
                ContentUnavailableView("Liste nicht gefunden", systemImage: "music.note.list")
            }
        }
    }
}

// MARK: - Start

private struct TransferStartView: View {
    @Environment(LibraryTransferModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    TransferIconTile(symbol: "arrow.triangle.2.circlepath", tint: settings.accent.color, size: 72)
                        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                    Text("Mediathek übertragen")
                        .font(.title2.bold())
                    Text("Übernimm Playlists und Lieblingssongs aus Spotify, YouTube Music oder SoundCloud. Klang sucht jeden Titel in freien, legalen Quellen – gefunden wird, was dort verfügbar ist.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .listRowBackground(Color.clear)

            TransferServiceSection()

            if !model.reports.isEmpty {
                Section("Frühere Übertragungen") {
                    ForEach(model.reports, id: \.date) { report in
                        NavigationLink(value: TransferRoute.report(report.date)) {
                            TransferReportRow(report: report)
                        }
                    }
                    .onDelete { offsets in
                        let doomed = offsets.map { model.reports[$0] }
                        for report in doomed {
                            model.deleteReport(report)
                        }
                    }
                }
            }

            Section {
                Label {
                    Text("Ausgewertet werden nur Titelinformationen (Titel, Interpret, Album, Dauer) – niemals Audiodaten. Alles bleibt auf diesem iPhone; zur Suche gehen Titel und Interpret an die freien Musikquellen.")
                } icon: {
                    Image(systemName: "hand.raised.fill")
                        .foregroundStyle(.tint)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Übertragen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Schließen") { dismiss() }
            }
        }
    }
}

/// Auswahl des Dienstes.
private struct TransferServiceSection: View {
    var body: some View {
        Section("Woher kommt deine Musik?") {
            ForEach(TransferService.allCases) { service in
                NavigationLink(value: TransferRoute.service(service)) {
                    HStack(spacing: 14) {
                        TransferIconTile(symbol: service.symbolName, tint: service.tint, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(service.displayName)
                                .font(.body.weight(.medium))
                            Text(service.subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}

/// Dienstauswahl, um weitere Daten zu einer laufenden Auswahl hinzuzufügen.
private struct TransferServicesListView: View {
    var body: some View {
        List {
            TransferServiceSection()
        }
        .navigationTitle("Daten hinzufügen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct TransferReportRow: View {
    let report: TransferReport

    var body: some View {
        HStack(spacing: 12) {
            TransferIconTile(symbol: report.service.symbolName, tint: report.service.tint, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(report.service.displayName)
                    .font(.body)
                Text("\(report.matchedCount) von \(report.totalCount) Titeln · \(report.date.formatted(date: .abbreviated, time: .omitted))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Anleitung je Dienst

private struct TransferServiceView: View {
    let service: TransferService

    private enum PickerMode {
        case files
        case folder
    }

    @Environment(LibraryTransferModel.self) private var model
    @State private var pickerMode: PickerMode = .files
    @State private var showsPicker = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    TransferIconTile(symbol: service.symbolName, tint: service.tint, size: 52)
                    Text(introduction)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            switch service {
            case .spotify:
                spotifySections
            case .youtubeMusic:
                youtubeSections
            case .soundcloud:
                soundcloudSections
            case .file:
                fileSections
            }
        }
        .navigationTitle(service.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(model.isReadingFiles)
        .overlay {
            if model.isReadingFiles {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                    Text("Dateien werden gelesen …")
                        .font(.subheadline.weight(.medium))
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .fileImporter(
            isPresented: $showsPicker,
            allowedContentTypes: pickerMode == .folder ? [.folder] : LibraryTransferModel.fileTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task { await model.importFiles(urls, service: service) }
            case .failure(let error):
                model.notice = .init(title: "Import fehlgeschlagen", message: KlangError(error).localizedDescription)
            }
        }
    }

    private var introduction: String {
        switch service {
        case .spotify:
            return "Übernimm deine Playlists, Lieblingssongs und meistgehörten Titel aus Spotify."
        case .youtubeMusic:
            return "Übernimm Playlists, deine Musik-Mediathek und meistgehörte Titel aus YouTube Music."
        case .soundcloud:
            return "Übernimm Likes und Playlists aus SoundCloud über Links oder Exportdateien."
        case .file:
            return "Playlists aus anderen Diensten oder Programmen – z. B. aus TuneMyMusic, Soundiiz, iTunes oder Winamp."
        }
    }

    private func pickFiles() {
        pickerMode = .files
        showsPicker = true
    }

    private func pickFolder() {
        pickerMode = .folder
        showsPicker = true
    }

    // MARK: Spotify

    @ViewBuilder
    private var spotifySections: some View {
        Section {
            NavigationLink(value: TransferRoute.spotify) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mit Spotify verbinden")
                        Text("Eigene Playlists und Lieblingssongs direkt lesen")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "link")
                }
            }
        } header: {
            Text("Weg 1 · Direkt")
        } footer: {
            Text("Benötigt einmalig eine kostenlose Spotify-Developer-App. Spotify verlangt dafür ein Premium-Konto.")
        }

        Section {
            GuideStep(number: 1, text: "Öffne auf spotify.com die Datenschutzseite deines Kontos und fordere unter „Daten herunterladen“ deine Kontodaten an.")
            GuideStep(number: 2, text: "Bestätige die E-Mail. Spotify stellt die ZIP-Datei meist innerhalb weniger Tage bereit.")
            GuideStep(number: 3, text: "Lade die ZIP-Datei herunter und wähle sie hier aus – Entpacken ist nicht nötig.")
            if let url = URL(string: "https://www.spotify.com/account/privacy/") {
                Link(destination: url) {
                    Label("Spotify-Datenschutzseite öffnen", systemImage: "safari")
                }
            }
            Button(action: pickFiles) {
                Label("Export auswählen (ZIP oder JSON)", systemImage: "doc.zipper")
            }
        } header: {
            Text("Weg 2 · Datenexport")
        } footer: {
            Text("Enthält deine Playlists, Lieblingssongs und – für „Meistgehört auf Spotify“ – deinen Wiedergabeverlauf.")
        }

        Section {
            Text("CSV-Dateien aus Exportify, TuneMyMusic oder Soundiiz werden automatisch erkannt.")
                .font(.subheadline)
            Button(action: pickFiles) {
                Label("CSV-Datei auswählen", systemImage: "tablecells")
            }
            NavigationLink(value: TransferRoute.paste(.spotify)) {
                Label("Spotify-Links einfügen", systemImage: "link.badge.plus")
            }
        } header: {
            Text("Weg 3 · CSV oder Links")
        }
    }

    // MARK: YouTube Music

    @ViewBuilder
    private var youtubeSections: some View {
        Section {
            GuideStep(number: 1, text: "Öffne Google Takeout und tippe auf „Auswahl aufheben“.")
            GuideStep(number: 2, text: "Wähle nur „YouTube und YouTube Music“. Bei den YouTube-Daten genügen Playlists und Musik – für „Meistgehört“ zusätzlich den Verlauf.")
            GuideStep(number: 3, text: "Stelle unter „Mehrere Formate“ den Verlauf auf JSON und erstelle den Export.")
            GuideStep(number: 4, text: "Lade die ZIP-Datei herunter und wähle sie hier aus – oder den entpackten Ordner.")
            if let url = URL(string: "https://takeout.google.com") {
                Link(destination: url) {
                    Label("Google Takeout öffnen", systemImage: "safari")
                }
            }
            Button(action: pickFiles) {
                Label("ZIP- oder CSV-Datei auswählen", systemImage: "doc.zipper")
            }
            Button(action: pickFolder) {
                Label("Entpackten Ordner auswählen", systemImage: "folder")
            }
        } header: {
            Text("Google Takeout")
        } footer: {
            Text("Takeout enthält zu jedem Titel nur die Video-ID. Titel und Interpret ermittelt Klang über die öffentliche oEmbed-Schnittstelle von YouTube – dabei wird nur der Videolink übertragen.")
        }

        Section {
            NavigationLink(value: TransferRoute.paste(.youtubeMusic)) {
                Label("Links einfügen", systemImage: "link.badge.plus")
            }
        } header: {
            Text("Einzelne Titel")
        } footer: {
            Text("Tippe in YouTube Music bei einem Song auf „Teilen“ › „Link kopieren“ und füge die Links hier ein – auch viele auf einmal.")
        }
    }

    // MARK: SoundCloud

    @ViewBuilder
    private var soundcloudSections: some View {
        Section {
            NavigationLink(value: TransferRoute.paste(.soundcloud)) {
                Label("Track-Links einfügen", systemImage: "link.badge.plus")
            }
        } header: {
            Text("Links")
        } footer: {
            Text("Tippe in SoundCloud bei einem Track auf „Teilen“ › „Link kopieren“. Titel und Interpret ermittelt Klang über die öffentliche oEmbed-Schnittstelle von SoundCloud.")
        }

        Section {
            Text("Likes und Playlists lassen sich mit Diensten wie TuneMyMusic oder Soundiiz als CSV-Datei exportieren.")
                .font(.subheadline)
            Button(action: pickFiles) {
                Label("CSV-Datei auswählen", systemImage: "tablecells")
            }
        } header: {
            Text("CSV-Export")
        } footer: {
            Text("SoundCloud gewährt Zugriff auf seine Programmierschnittstelle nur mit kostenpflichtigem Abo. Klang nutzt deshalb Links und Exportdateien.")
        }
    }

    // MARK: Dateien

    @ViewBuilder
    private var fileSections: some View {
        Section {
            Button(action: pickFiles) {
                Label("Dateien auswählen", systemImage: "doc.badge.plus")
            }
            Button(action: pickFolder) {
                Label("Ordner auswählen", systemImage: "folder")
            }
            NavigationLink(value: TransferRoute.paste(.file)) {
                Label("Titelliste einfügen", systemImage: "text.badge.plus")
            }
        } footer: {
            Text("Unterstützt: CSV (Exportify, TuneMyMusic, Soundiiz, Google Takeout), M3U/M3U8, PLS, Textlisten im Format „Interpret – Titel“, Spotify-JSON und ZIP-Archive.")
        }
    }
}

// MARK: - Einfügen

private struct TransferPasteView: View {
    let service: TransferService

    @Environment(LibraryTransferModel.self) private var model
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .frame(minHeight: 220)
                    .font(.callout)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($isFocused)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(placeholder)
                                .font(.callout)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
            } footer: {
                Text(hint)
            }

            Section {
                PasteButton(payloadType: String.self) { strings in
                    let pasted = strings.joined(separator: "\n")
                    Task { @MainActor in
                        text += (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + pasted
                    }
                }
                if !text.isEmpty {
                    Button(role: .destructive) {
                        text = ""
                    } label: {
                        Label("Leeren", systemImage: "xmark.circle")
                    }
                }
            }
        }
        .navigationTitle("Titel einfügen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Übernehmen") {
                    isFocused = false
                    model.importText(text, service: service)
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var placeholder: String {
        switch service {
        case .youtubeMusic: return "https://music.youtube.com/watch?v=…\nhttps://youtu.be/…"
        case .soundcloud: return "https://soundcloud.com/kuenstler/titel\nhttps://on.soundcloud.com/…"
        case .spotify: return "https://open.spotify.com/track/…"
        case .file: return "Interpret – Titel\nInterpret – Titel"
        }
    }

    private var hint: String {
        switch service {
        case .youtubeMusic, .soundcloud, .spotify:
            return "Ein Link pro Zeile. Titel und Interpret werden über die öffentliche oEmbed-Schnittstelle des Dienstes ermittelt. Playlist-Links können ohne Anmeldung nicht gelesen werden – füge die einzelnen Titel ein."
        case .file:
            return "Eine Zeile pro Titel im Format „Interpret – Titel“. Links zu YouTube, SoundCloud und Spotify werden ebenfalls erkannt."
        }
    }
}

// MARK: - Auswahl prüfen

private struct TransferReviewView: View {
    @Environment(LibraryTransferModel.self) private var model
    @State private var confirmsDiscard = false

    private var allSelected: Bool {
        !model.prepared.playlists.isEmpty && model.selectedPlaylistIDs.count == model.prepared.playlists.count
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(model.prepared.entryCount) Titel in \(model.prepared.playlists.count) \(model.prepared.playlists.count == 1 ? "Liste" : "Listen")")
                        .font(.title2.bold())
                    if !model.importedSources.isEmpty {
                        Text("Aus " + model.importedSources.joined(separator: ", "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                }
                .padding(.vertical, 4)
            }

            if let error = model.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Button {
                        model.start()
                    } label: {
                        Label("Fortsetzen", systemImage: "arrow.clockwise")
                    }
                } footer: {
                    Text("Bereits gefundene Titel werden nicht erneut gesucht.")
                }
            }

            if !model.prepared.warnings.isEmpty {
                Section {
                    DisclosureGroup {
                        ForEach(Array(model.prepared.warnings.enumerated()), id: \.offset) { _, warning in
                            Text(warning)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } label: {
                        Label(model.prepared.warnings.count == 1 ? "1 Hinweis" : "\(model.prepared.warnings.count) Hinweise", systemImage: "info.circle")
                    }
                }
            }

            Section {
                ForEach(model.prepared.playlists) { playlist in
                    TransferPlaylistSelectionRow(
                        playlist: playlist,
                        isSelected: model.selectedPlaylistIDs.contains(playlist.id)
                    ) {
                        model.toggleSelection(playlist.id)
                    }
                }
            } header: {
                HStack {
                    Text("Auswahl")
                    Spacer()
                    Button(allSelected ? "Keine" : "Alle") {
                        model.setAllSelected(!allSelected)
                    }
                    .font(.subheadline)
                    .textCase(nil)
                }
            } footer: {
                Text("Playlists werden in Klang als eigene Playlists angelegt, Lieblingssongs als Favoriten markiert. Bereits übertragene Playlists werden ergänzt statt doppelt angelegt.")
            }

            Section {
                NavigationLink(value: TransferRoute.services) {
                    Label("Weitere Daten hinzufügen", systemImage: "plus.circle")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            startBar
        }
        .navigationTitle("Auswahl prüfen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Verwerfen") {
                    confirmsDiscard = true
                }
            }
        }
        .confirmationDialog("Eingelesene Daten verwerfen?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Verwerfen", role: .destructive) {
                model.startOver()
            }
        }
    }

    private var startBar: some View {
        let count = model.selectedUniqueEntryCount
        return VStack(spacing: 6) {
            Button {
                model.start()
            } label: {
                Text(count == 0 ? "Nichts ausgewählt" : "\(count) Titel übertragen")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .disabled(count == 0)
            if count > 0 {
                Text("Dauer etwa \(model.estimatedMinutes) Min. · Gesucht wird in den aktivierten freien Quellen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.bar)
    }
}

private struct TransferPlaylistSelectionRow: View {
    let playlist: TransferPlaylist
    let isSelected: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        .contentTransition(.symbolEffect(.replace))
                    TransferIconTile(symbol: playlist.symbolName, tint: playlist.service.tint, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playlist.name)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("\(playlist.entries.count) Titel · \(playlist.service.displayName)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let note = playlist.note {
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            NavigationLink(value: TransferRoute.entries(playlist.id)) {
                Image(systemName: "info.circle")
                    .font(.title3)
                    .foregroundStyle(.tint)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Titel von „\(playlist.name)“ anzeigen")
        }
        .sensoryFeedback(.selection, trigger: isSelected)
    }
}

/// Eingelesene Titel einer Liste (zur Kontrolle vor dem Abgleich).
private struct TransferEntriesView: View {
    let playlist: TransferPlaylist

    var body: some View {
        List {
            ForEach(Array(playlist.entries.enumerated()), id: \.offset) { index, entry in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(index + 1)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 26, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title.isEmpty ? entry.displayText : entry.title)
                            .lineLimit(2)
                        let details = [entry.artist, entry.album ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !details.isEmpty {
                            Text(details)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if entry.needsResolution {
                            Text("Titel wird beim Abgleich ermittelt")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Spacer(minLength: 0)
                    if let duration = entry.duration {
                        Text(KlangFormat.duration(duration))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Fortschritt

private struct TransferProgressView: View {
    @Environment(LibraryTransferModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsCancel = false

    var body: some View {
        let progress = model.progress
        let fraction = progress?.fraction ?? 0
        VStack(spacing: 22) {
            Spacer()
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.18), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(.tint, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.35), value: fraction)
                if (progress?.total ?? 0) == 0 {
                    ProgressView()
                        .controlSize(.large)
                } else {
                    Text("\(Int((fraction * 100).rounded())) %")
                        .font(.title.bold().monospacedDigit())
                        .contentTransition(.numericText())
                }
            }
            .frame(width: 170, height: 170)

            VStack(spacing: 6) {
                Text(title(for: progress))
                    .font(.title3.bold())
                if let progress, progress.total > 0 {
                    Text("\(progress.completed) von \(progress.total)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                Text(currentText(of: progress))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 30)
            }
            .animation(.snappy, value: progress)

            Spacer()

            Text("Du kannst dieses Fenster schließen – die Übertragung läuft weiter, solange Klang geöffnet ist.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)

            Button(role: .destructive) {
                confirmsCancel = true
            } label: {
                Text("Abbrechen")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .padding(.horizontal, 30)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity)
        .navigationTitle("Übertragung läuft")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Ausblenden") { dismiss() }
            }
        }
        .confirmationDialog("Übertragung abbrechen?", isPresented: $confirmsCancel, titleVisibility: .visible) {
            Button("Abbrechen", role: .destructive) {
                model.cancel()
            }
            Button("Weiter übertragen", role: .cancel) {}
        } message: {
            Text("Bereits gefundene Titel werden beim nächsten Versuch nicht erneut gesucht.")
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func currentText(of progress: TransferProgress?) -> String {
        let text = progress?.currentText ?? ""
        return text.isEmpty ? " " : text
    }

    private func title(for progress: TransferProgress?) -> String {
        switch progress?.phase {
        case .resolving: return "Links werden aufgelöst"
        case .matching: return "Titel werden gesucht"
        case nil: return "Wird vorbereitet"
        }
    }
}

// MARK: - Bericht

private struct TransferReportView: View {
    let report: TransferReport
    let isCurrent: Bool

    @Environment(LibraryTransferModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                TransferSummaryHeader(report: report)
            }
            .listRowBackground(Color.clear)

            Section("Ergebnis") {
                ForEach(report.results) { result in
                    NavigationLink(value: TransferRoute.result(reportDate: report.date, resultID: result.id)) {
                        HStack(spacing: 12) {
                            TransferIconTile(symbol: result.symbolName, tint: result.service.tint, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(result.name)
                                    .lineLimit(1)
                                Text(result.outcomeText)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Text("\(result.matchedCount)/\(result.matches.count)")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if report.unmatchedCount > 0 {
                Section {
                    Button {
                        model.rematch(report)
                    } label: {
                        Label("Nicht gefundene erneut suchen", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.isWorking)
                    if !settings.hasJamendoKey {
                        NavigationLink {
                            JamendoSetupView()
                        } label: {
                            Label("Suche mit Jamendo-Zugang erweitern", systemImage: "key")
                        }
                    }
                } footer: {
                    Text("Klang findet nur Titel, die bei Audius, Jamendo, im Internet Archive oder über Openverse frei verfügbar sind. Kommerzielle Hits fehlen dort meist – tippe in einer Liste auf die Lupe, um ähnliche Musik zu finden.")
                }
            }

            Section {
                ShareLink(item: LibraryTransferModel.shareText(for: report)) {
                    Label("Bericht teilen", systemImage: "square.and.arrow.up")
                }
            }
        }
        .navigationTitle("Ergebnis")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isCurrent {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

private struct TransferSummaryHeader: View {
    let report: TransferReport

    private var fraction: Double {
        report.totalCount > 0 ? Double(report.matchedCount) / Double(report.totalCount) : 0
    }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.18), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(.tint, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(Int((fraction * 100).rounded())) %")
                        .font(.title.bold().monospacedDigit())
                    Text("gefunden")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 130, height: 130)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Int((fraction * 100).rounded())) Prozent gefunden")

            Text("\(report.matchedCount) von \(report.totalCount) Titeln")
                .font(.title3.bold())
            Text("\(report.service.displayName) · \(report.date.formatted(date: .abbreviated, time: .shortened))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

/// Gefundene und fehlende Titel einer übertragenen Liste.
private struct TransferResultView: View {
    let result: TransferPlaylistResult

    @Environment(PlaybackController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library

    private struct MatchedItem: Identifiable {
        let entry: TransferEntry
        let track: Track
        var id: String { track.id }
    }

    /// Gefundene Titel ohne Doppelte (zwei Einträge können auf denselben Titel passen).
    private var matchedItems: [MatchedItem] {
        var seen = Set<String>()
        return result.matches.compactMap { match in
            guard let track = match.track, seen.insert(track.id).inserted else { return nil }
            return MatchedItem(entry: match.entry, track: track)
        }
    }

    var body: some View {
        let items = matchedItems
        let tracks = items.map(\.track)
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.name)
                        .font(.title2.bold())
                    Text("\(result.matchedCount) von \(result.matches.count) Titeln gefunden · \(result.outcomeText)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                if !tracks.isEmpty {
                    PlayShuffleButtons(
                        play: { player.play(tracks, title: result.name) },
                        shuffle: { player.shuffle(tracks, title: result.name) }
                    )
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
                if let openRoute {
                    Button {
                        open(openRoute)
                    } label: {
                        Label(openTitle, systemImage: "arrow.up.forward.app")
                    }
                }
            }

            if !items.isEmpty {
                Section("Gefunden · \(items.count)") {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        VStack(alignment: .leading, spacing: 0) {
                            TrackRow(track: item.track) {
                                player.play(tracks, startingAt: index, title: result.name)
                            }
                            if originalDiffers(item.entry, from: item.track) {
                                Text("Original: \(item.entry.displayText)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .padding(.leading, 60)
                                    .padding(.bottom, 2)
                            }
                        }
                    }
                }
            }

            let missing = result.unmatchedEntries
            if !missing.isEmpty {
                Section {
                    ForEach(Array(missing.enumerated()), id: \.offset) { _, entry in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title.isEmpty ? entry.displayText : entry.title)
                                    .lineLimit(1)
                                if !entry.artist.isEmpty {
                                    Text(entry.artist)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            if !entry.needsResolution {
                                Button {
                                    search(entry)
                                } label: {
                                    Image(systemName: "magnifyingglass")
                                        .font(.body.weight(.semibold))
                                        .frame(width: 36, height: 36)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("In Klang nach „\(entry.displayText)“ suchen")
                            }
                        }
                        .contextMenu {
                            Button {
                                UIPasteboard.general.string = entry.displayText
                            } label: {
                                Label("Kopieren", systemImage: "doc.on.doc")
                            }
                            if let link = entry.link {
                                Link(destination: link) {
                                    Label("Original öffnen", systemImage: "safari")
                                }
                            }
                        }
                    }
                } header: {
                    Text("Nicht gefunden · \(missing.count)")
                } footer: {
                    Text("Diese Titel sind in den freien Quellen nicht verfügbar. Mit der Lupe suchst du in Klang nach dem Titel oder ähnlicher Musik.")
                }
            }
        }
        .navigationTitle(result.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var openRoute: Route? {
        switch result.kind {
        case .likedSongs:
            return result.matchedCount > 0 ? .librarySection(.favorites) : nil
        case .library:
            return result.matchedCount > 0 ? .librarySection(.songs) : nil
        case .playlist:
            guard let id = result.createdPlaylistID, library.playlist(id: id) != nil else { return nil }
            return .userPlaylist(id)
        }
    }

    private var openTitle: String {
        switch result.kind {
        case .likedSongs: return "Lieblingssongs öffnen"
        case .library: return "Songs öffnen"
        case .playlist: return "Playlist öffnen"
        }
    }

    private func originalDiffers(_ entry: TransferEntry, from track: Track) -> Bool {
        guard !entry.title.isEmpty else { return false }
        return entry.title.normalizedForSearch != track.title.normalizedForSearch
            || entry.primaryArtist.normalizedForSearch != TrackTitleCleaner.primaryArtist(track.artistName).normalizedForSearch
    }

    /// Schließt das Sheet und öffnet das Ziel in der Mediathek.
    private func open(_ route: Route) {
        router.sheet = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            router.selectedTab = .library
            router.paths[.library] = [route]
        }
    }

    private func search(_ entry: TransferEntry) {
        router.sheet = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            router.search(entry.searchQuery)
        }
    }
}
