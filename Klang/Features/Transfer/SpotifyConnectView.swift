import AuthenticationServices
import SwiftUI
import UIKit
import KlangCore

/// Eine laufende Spotify-Verbindung. Das Zugriffstoken liegt nur im Arbeitsspeicher
/// und verschwindet, sobald die Ansicht geschlossen wird.
@MainActor
@Observable
final class SpotifyImportSession {
    enum Phase: Equatable {
        case idle
        case authorizing
        case loadingPlaylists
        case ready
        case loadingLibrary
    }

    private(set) var phase: Phase = .idle
    private(set) var user: SpotifyLibraryClient.User?
    private(set) var playlists: [SpotifyLibraryClient.PlaylistSummary] = []
    var selectedIDs: Set<String> = []
    var includeLikedSongs = true
    private(set) var loadCompleted = 0
    private(set) var loadTotal = 0
    private(set) var loadingName = ""
    var errorText: String?

    @ObservationIgnored private var token: SpotifyLibraryClient.Token?

    var isConnected: Bool { user != nil }

    var ownPlaylists: [SpotifyLibraryClient.PlaylistSummary] {
        playlists.filter(\.isOwnOrCollaborative)
    }

    var followedPlaylists: [SpotifyLibraryClient.PlaylistSummary] {
        playlists.filter { !$0.isOwnOrCollaborative }
    }

    var selectionCount: Int {
        selectedIDs.count + (includeLikedSongs ? 1 : 0)
    }

    /// Anmeldung per PKCE in einem privaten Browserfenster, danach Konto und Playlists laden.
    func connect(clientID: String, authenticate: (URL) async throws -> URL) async {
        let client = SpotifyLibraryClient(clientID: clientID)
        errorText = nil
        do {
            let authorization = try client.makeAuthorization()
            phase = .authorizing
            let callbackURL = try await authenticate(authorization.url)
            let token = try await client.completeAuthorization(callbackURL: callbackURL, authorization: authorization)
            phase = .loadingPlaylists
            let user = try await client.currentUser(token: token)
            let playlists = try await client.playlists(token: token, user: user)
            self.token = token
            self.user = user
            self.playlists = playlists
            selectedIDs = Set(playlists.filter(\.isOwnOrCollaborative).map(\.id))
            phase = .ready
        } catch {
            disconnect()
            if let authError = error as? ASWebAuthenticationSessionError, authError.code == .canceledLogin {
                return
            }
            let klangError = KlangError(error)
            if !klangError.isCancellation {
                errorText = klangError.localizedDescription
            }
        }
    }

    /// Lädt die ausgewählten Playlists und (optional) die Lieblingssongs.
    func loadSelection(clientID: String) async -> TransferParseResult? {
        guard let token else { return nil }
        if token.isExpired {
            disconnect()
            errorText = "Die Spotify-Sitzung ist abgelaufen. Bitte melde dich erneut an."
            return nil
        }
        let client = SpotifyLibraryClient(clientID: clientID)
        let chosen = playlists.filter { selectedIDs.contains($0.id) && $0.isOwnOrCollaborative }
        phase = .loadingLibrary
        loadCompleted = 0
        loadTotal = chosen.count + (includeLikedSongs ? 1 : 0)
        loadingName = ""
        errorText = nil
        do {
            let result = try await client.loadLibrary(
                token: token,
                playlists: chosen,
                includeLikedSongs: includeLikedSongs
            ) { [weak self] completed, total, name in
                Task { @MainActor in
                    self?.updateLoadProgress(completed: completed, total: total, name: name)
                }
            }
            phase = .ready
            return result
        } catch {
            phase = .ready
            let klangError = KlangError(error)
            if !klangError.isCancellation {
                errorText = klangError.localizedDescription
            }
            if self.token?.isExpired == true {
                disconnect()
            }
            return nil
        }
    }

    private func updateLoadProgress(completed: Int, total: Int, name: String) {
        guard phase == .loadingLibrary, completed >= loadCompleted else { return }
        loadCompleted = completed
        loadTotal = total
        loadingName = name
    }

    func toggle(_ id: String) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    /// Verwirft Token und geladene Daten.
    func disconnect() {
        token = nil
        user = nil
        playlists = []
        selectedIDs = []
        phase = .idle
    }
}

/// Spotify verbinden: einmalige Einrichtung der Client-ID, Anmeldung und Auswahl der Playlists.
struct SpotifyConnectView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryTransferModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    @State private var session = SpotifyImportSession()
    @State private var clientIDInput = ""
    @State private var clientIDError: String?
    @State private var confirmsRemoveClientID = false

    var body: some View {
        List {
            if !settings.hasSpotifyClientID {
                setupSections
            } else if !session.isConnected {
                loginSections
            } else {
                selectionSections
            }
        }
        .navigationTitle("Spotify verbinden")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if session.isConnected {
                importBar
            }
        }
        .confirmationDialog("Client ID entfernen?", isPresented: $confirmsRemoveClientID, titleVisibility: .visible) {
            Button("Entfernen", role: .destructive) {
                session.disconnect()
                settings.setSpotifyClientID(nil)
                toasts.show("Spotify-Zugang entfernt", symbol: "key")
            }
        } message: {
            Text("Du kannst sie jederzeit erneut eintragen.")
        }
    }

    // MARK: Einrichtung

    @ViewBuilder
    private var setupSections: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("Einmalige Einrichtung")
                    .font(.headline)
                Text("Spotify erlaubt den Zugriff auf deine Playlists nur über eine eigene, kostenlose Developer-App. Die Einrichtung dauert etwa drei Minuten.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }

        Section("So geht’s") {
            GuideStep(number: 1, text: "Öffne das Spotify-Developer-Dashboard und melde dich mit deinem Spotify-Konto an.")
            GuideStep(number: 2, text: "Tippe auf „Create app“. Name und Beschreibung sind frei wählbar, z. B. „Music Übertragung“.")
            GuideStep(number: 3, text: "Trage als Redirect URI genau diese Adresse ein und wähle als API „Web API“:")
            HStack {
                Text(SpotifyLibraryClient.redirectURI)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                Spacer()
                Button {
                    UIPasteboard.general.string = SpotifyLibraryClient.redirectURI
                    toasts.show("Adresse kopiert", symbol: "doc.on.doc")
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Redirect URI kopieren")
            }
            GuideStep(number: 4, text: "Speichere die App, öffne ihre Einstellungen und kopiere die „Client ID“.")
            if let dashboard = URL(string: "https://developer.spotify.com/dashboard") {
                Link(destination: dashboard) {
                    Label("Developer-Dashboard öffnen", systemImage: "safari")
                }
            }
        }

        Section {
            TextField("Client ID (32 Zeichen)", text: $clientIDInput)
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit(saveClientID)
            Button("Sichern", action: saveClientID)
                .disabled(clientIDInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let clientIDError {
                Text(clientIDError)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Client ID")
        } footer: {
            Text("Die Client ID wird nur in der Keychain dieses iPhones gespeichert. Spotify verlangt für Apps im Entwicklungsmodus ein Premium-Konto – ohne Premium nutze den Datenexport.")
        }
    }

    private func saveClientID() {
        let candidate = clientIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return }
        guard SpotifyLibraryClient.isValidClientID(candidate) else {
            clientIDError = "Eine Client ID besteht aus 32 Zeichen (0–9 und a–f). Bitte prüfe die Eingabe."
            return
        }
        clientIDError = nil
        clientIDInput = ""
        settings.setSpotifyClientID(candidate.lowercased())
        toasts.show("Client ID gesichert", symbol: "checkmark.shield")
    }

    // MARK: Anmeldung

    @ViewBuilder
    private var loginSections: some View {
        Section {
            VStack(spacing: 14) {
                TransferIconTile(symbol: TransferService.spotify.symbolName, tint: TransferService.spotify.tint, size: 64)
                Text("Melde dich bei Spotify an, um deine Playlists auszuwählen.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    Task { await connect() }
                } label: {
                    HStack(spacing: 8) {
                        if session.phase == .authorizing || session.phase == .loadingPlaylists {
                            ProgressView()
                                .tint(.white)
                        }
                        Text(loginButtonTitle)
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .disabled(session.phase != .idle)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }

        if let errorText = session.errorText {
            Section {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }

        Section {
            Label {
                Text("Music fragt nur Lesezugriff auf Playlists und gespeicherte Titel an. Die Anmeldung läuft in einem privaten Browserfenster; das Zugriffstoken bleibt im Arbeitsspeicher und wird nie gespeichert.")
            } icon: {
                Image(systemName: "lock.shield")
                    .foregroundStyle(.tint)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            Button(role: .destructive) {
                confirmsRemoveClientID = true
            } label: {
                Label("Client ID entfernen", systemImage: "trash")
            }
        }
    }

    private var loginButtonTitle: String {
        switch session.phase {
        case .authorizing: return "Anmeldung läuft …"
        case .loadingPlaylists: return "Playlists werden geladen …"
        default: return "Bei Spotify anmelden"
        }
    }

    private func connect() async {
        guard let clientID = CredentialStore.shared.spotifyClientID else { return }
        let authenticationSession = webAuthenticationSession
        await session.connect(clientID: clientID) { url in
            try await authenticationSession.authenticate(
                using: url,
                callbackURLScheme: SpotifyLibraryClient.callbackScheme,
                preferredBrowserSession: .ephemeral
            )
        }
    }

    // MARK: Auswahl

    @ViewBuilder
    private var selectionSections: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Verbunden")
                        .font(.headline)
                    if let user = session.user {
                        Text(user.displayName ?? user.id)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Trennen") {
                    session.disconnect()
                }
                .buttonStyle(.borderless)
                .disabled(session.phase == .loadingLibrary)
            }
        }

        if let errorText = session.errorText {
            Section {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }

        Section {
            Toggle(isOn: Binding(get: { session.includeLikedSongs }, set: { session.includeLikedSongs = $0 })) {
                Label("Lieblingssongs", systemImage: "star.fill")
            }
        } footer: {
            Text("Gespeicherte Titel werden in Music als Lieblingssongs markiert.")
        }

        Section {
            if session.ownPlaylists.isEmpty {
                Text("Keine eigenen Playlists gefunden.")
                    .foregroundStyle(.secondary)
            }
            ForEach(session.ownPlaylists) { playlist in
                SpotifyPlaylistRow(playlist: playlist, isSelected: session.selectedIDs.contains(playlist.id), isEnabled: true) {
                    session.toggle(playlist.id)
                }
            }
        } header: {
            HStack {
                Text("Eigene Playlists · \(session.ownPlaylists.count)")
                Spacer()
                if !session.ownPlaylists.isEmpty {
                    let allSelected = session.ownPlaylists.allSatisfy { session.selectedIDs.contains($0.id) }
                    Button(allSelected ? "Keine" : "Alle") {
                        if allSelected {
                            session.selectedIDs.subtract(session.ownPlaylists.map(\.id))
                        } else {
                            session.selectedIDs.formUnion(session.ownPlaylists.map(\.id))
                        }
                    }
                    .font(.subheadline)
                    .textCase(nil)
                }
            }
        }

        if !session.followedPlaylists.isEmpty {
            Section {
                ForEach(session.followedPlaylists) { playlist in
                    SpotifyPlaylistRow(playlist: playlist, isSelected: false, isEnabled: false) {}
                }
            } header: {
                Text("Gefolgte Playlists · \(session.followedPlaylists.count)")
            } footer: {
                Text("Spotify gibt den Inhalt fremder Playlists an Developer-Apps nicht heraus. Speichere sie in Spotify als eigene Kopie („Zu Playlist hinzufügen“ › „Neue Playlist“), dann kann Music sie übertragen.")
            }
        }
    }

    private var importBar: some View {
        VStack(spacing: 6) {
            if session.phase == .loadingLibrary {
                ProgressView(value: Double(session.loadCompleted), total: Double(max(session.loadTotal, 1)))
                Text(session.loadingName.isEmpty ? "Wird geladen …" : "Lade „\(session.loadingName)“ …")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Button {
                    Task { await importSelection() }
                } label: {
                    Text(session.selectionCount == 1 ? "1 Liste übernehmen" : "\(session.selectionCount) Listen übernehmen")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .disabled(session.selectionCount == 0)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.bar)
    }

    private func importSelection() async {
        guard let clientID = CredentialStore.shared.spotifyClientID else { return }
        guard let result = await session.loadSelection(clientID: clientID) else { return }
        let accountName = session.user?.displayName
        if result.entryCount > 0 {
            // Token wird nicht mehr gebraucht.
            session.disconnect()
        }
        model.importSpotifyLibrary(result, accountName: accountName)
    }
}

private struct SpotifyPlaylistRow: View {
    let playlist: SpotifyLibraryClient.PlaylistSummary
    let isSelected: Bool
    let isEnabled: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                Image(systemName: isEnabled ? (isSelected ? "checkmark.circle.fill" : "circle") : "lock.circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name)
                        .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var subtitle: String {
        var parts: [String] = []
        if let count = playlist.trackCount {
            parts.append(count == 1 ? "1 Titel" : "\(count) Titel")
        }
        if let owner = playlist.ownerName, !playlist.isOwnOrCollaborative {
            parts.append("von \(owner)")
        }
        return parts.isEmpty ? "Playlist" : parts.joined(separator: " · ")
    }
}
