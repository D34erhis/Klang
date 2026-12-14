import SwiftUI
import SwiftData
import PhotosUI
import KlangCore

/// Playlist erstellen oder bearbeiten: Name, Beschreibung und eigenes Cover.
struct PlaylistEditorView: View {
    enum Mode {
        case create([Track])
        case edit(UUID)
    }

    let mode: Mode
    /// In einen bestehenden Navigationsstapel eingebettet (z. B. „Zu Playlist hinzufügen“).
    var embedded = false
    /// Wird nach dem Sichern aufgerufen (statt die Ansicht selbst zu schließen).
    var onFinish: ((UserPlaylist) -> Void)? = nil

    @Environment(LibraryStore.self) private var library
    @Environment(ToastCenter.self) private var toasts
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var details = ""
    @State private var coverData: Data?
    @State private var coverImage: UIImage?
    @State private var photoItem: PhotosPickerItem?
    @State private var isLoadingPhoto = false
    @State private var didLoad = false
    @FocusState private var isNameFocused: Bool

    private var isCreating: Bool {
        if case .create = mode { return true }
        return false
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        if embedded {
            form
        } else {
            NavigationStack {
                form
            }
        }
    }

    private var form: some View {
        Form {
            Section {
                VStack(spacing: 14) {
                    coverPreview
                        .frame(width: 180, height: 180)
                        .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                        .overlay {
                            if isLoadingPhoto {
                                ProgressView()
                                    .controlSize(.large)
                            }
                        }
                    HStack(spacing: 16) {
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label(coverData == nil ? "Cover auswählen" : "Cover ändern", systemImage: "photo")
                        }
                        if coverData != nil {
                            Button(role: .destructive) {
                                withAnimation {
                                    coverData = nil
                                    coverImage = nil
                                    photoItem = nil
                                }
                            } label: {
                                Label("Entfernen", systemImage: "trash")
                            }
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            Section("Name") {
                TextField("Playlist-Name", text: $name)
                    .focused($isNameFocused)
                    .submitLabel(.done)
                    .onSubmit {
                        if !trimmedName.isEmpty { save() }
                    }
            }

            Section("Beschreibung") {
                TextField("Optional", text: $details, axis: .vertical)
                    .lineLimit(2...6)
            }

            if case .create(let tracks) = mode, !tracks.isEmpty {
                Section {
                    Label(
                        tracks.count == 1 ? "„\(tracks[0].title)“ wird hinzugefügt" : "\(KlangFormat.trackCount(tracks.count)) werden hinzugefügt",
                        systemImage: "music.note.list"
                    )
                    .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(isCreating ? "Neue Playlist" : "Playlist bearbeiten")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !embedded {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(isCreating ? "Erstellen" : "Sichern") {
                    save()
                }
                .fontWeight(.semibold)
                .disabled(trimmedName.isEmpty || isLoadingPhoto)
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { await loadPhoto(item) }
        }
        .onAppear(perform: loadInitialValues)
    }

    @ViewBuilder
    private var coverPreview: some View {
        if let coverImage {
            Image(uiImage: coverImage)
                .resizable()
                .scaledToFill()
                .frame(width: 180, height: 180)
                .clipShape(RoundedRectangle(cornerRadius: KlangMetrics.largeCorner, style: .continuous))
        } else if case .edit(let id) = mode, let playlist = library.playlist(id: id), playlist.coverImageData == nil || coverData != nil {
            UserPlaylistCover(playlist: playlist, cornerRadius: KlangMetrics.largeCorner, pointSize: 180)
        } else {
            ZStack {
                KlangGradients.seeded(trimmedName.isEmpty ? "Neue Playlist" : trimmedName)
                Image(systemName: "music.note.list")
                    .font(.system(size: 56, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .clipShape(RoundedRectangle(cornerRadius: KlangMetrics.largeCorner, style: .continuous))
        }
    }

    private func loadInitialValues() {
        guard !didLoad else { return }
        didLoad = true
        switch mode {
        case .create:
            isNameFocused = true
        case .edit(let id):
            guard let playlist = library.playlist(id: id) else { return }
            name = playlist.name
            details = playlist.details
            coverData = playlist.coverImageData
            coverImage = playlist.coverImageData.flatMap { ImagePipeline.downsample(data: $0, maxPixelSize: 600) }
        }
    }

    /// Lädt das gewählte Foto und verkleinert es (spart Speicher in der Datenbank).
    private func loadPhoto(_ item: PhotosPickerItem) async {
        isLoadingPhoto = true
        defer { isLoadingPhoto = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            let prepared = await Task.detached(priority: .userInitiated) { () -> (Data, UIImage)? in
                guard let image = ImagePipeline.downsample(data: data, maxPixelSize: 1200),
                      let jpeg = image.jpegData(compressionQuality: 0.85) else { return nil }
                return (jpeg, image)
            }.value
            guard let prepared else {
                toasts.showError("Das Bild konnte nicht gelesen werden.")
                return
            }
            withAnimation {
                coverData = prepared.0
                coverImage = prepared.1
            }
        } catch {
            toasts.showError("Das Bild konnte nicht geladen werden.")
        }
    }

    private func save() {
        let finalName = trimmedName
        guard !finalName.isEmpty else { return }
        let description = details.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .create(let tracks):
            let playlist = library.createPlaylist(name: finalName, details: description, tracks: tracks, coverImageData: coverData)
            toasts.show("Playlist „\(playlist.name)“ erstellt", symbol: "checkmark")
            if let onFinish {
                onFinish(playlist)
            } else {
                dismiss()
                if tracks.isEmpty {
                    router.open(.userPlaylist(playlist.playlistID))
                }
            }
        case .edit(let id):
            if let playlist = library.playlist(id: id) {
                library.updatePlaylist(playlist, name: finalName, details: description, coverImageData: coverData)
                onFinish?(playlist)
            }
            if onFinish == nil {
                dismiss()
            }
        }
    }
}

// MARK: - Zu Playlist hinzufügen

/// Auswahl einer Playlist für einen oder mehrere Titel.
struct AddToPlaylistSheet: View {
    let tracks: [Track]

    @Query(sort: [SortDescriptor(\UserPlaylist.updatedAt, order: .reverse)]) private var playlists: [UserPlaylist]

    @Environment(LibraryStore.self) private var library
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss

    @State private var filterText = ""
    @State private var duplicatePrompt: DuplicatePrompt?

    private struct DuplicatePrompt: Identifiable {
        let playlist: UserPlaylist
        let newTracks: [Track]
        var id: UUID { playlist.playlistID }
    }

    private var filteredPlaylists: [UserPlaylist] {
        let tokens = filterText.searchTokens
        guard !tokens.isEmpty else { return playlists }
        return playlists.filter { playlist in
            tokens.allSatisfy { playlist.name.normalizedForSearch.contains($0) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        PlaylistEditorView(mode: .create(tracks), embedded: true) { _ in
                            dismiss()
                        }
                    } label: {
                        Label("Neue Playlist …", systemImage: "plus")
                            .foregroundStyle(.tint)
                    }
                }

                if !filteredPlaylists.isEmpty {
                    Section("Meine Playlists") {
                        ForEach(filteredPlaylists) { playlist in
                            Button {
                                add(to: playlist)
                            } label: {
                                HStack(spacing: 12) {
                                    UserPlaylistCover(playlist: playlist, cornerRadius: KlangMetrics.smallCorner, pointSize: 48)
                                        .frame(width: 48, height: 48)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(playlist.name)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(KlangFormat.trackCount(playlist.entries.count))
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    if containsAll(playlist) {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                            .accessibilityLabel("Bereits enthalten")
                                    }
                                }
                            }
                        }
                    }
                } else if !playlists.isEmpty {
                    ContentUnavailableView.search(text: filterText)
                }
            }
            .searchable(text: $filterText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Playlists durchsuchen")
            .navigationTitle(tracks.count == 1 ? "Zu Playlist hinzufügen" : "\(KlangFormat.trackCount(tracks.count)) hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
            .confirmationDialog(
                "Bereits in der Playlist",
                isPresented: Binding(get: { duplicatePrompt != nil }, set: { if !$0 { duplicatePrompt = nil } }),
                titleVisibility: .visible,
                presenting: duplicatePrompt
            ) { prompt in
                Button(tracks.count == 1 ? "Trotzdem hinzufügen" : "Alle hinzufügen") {
                    library.addTracks(tracks, to: prompt.playlist)
                    toasts.show("Zu „\(prompt.playlist.name)“ hinzugefügt", symbol: "text.badge.plus")
                    dismiss()
                }
                if !prompt.newTracks.isEmpty {
                    Button("Nur neue hinzufügen (\(prompt.newTracks.count))") {
                        library.addTracks(prompt.newTracks, to: prompt.playlist)
                        toasts.show("Zu „\(prompt.playlist.name)“ hinzugefügt", symbol: "text.badge.plus")
                        dismiss()
                    }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { prompt in
                Text(tracks.count == 1
                     ? "Dieser Titel ist bereits in „\(prompt.playlist.name)“."
                     : "\(tracks.count - prompt.newTracks.count) der Titel sind bereits in „\(prompt.playlist.name)“.")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func containsAll(_ playlist: UserPlaylist) -> Bool {
        let ids = Set(playlist.entries.map(\.trackID))
        return !tracks.isEmpty && tracks.allSatisfy { ids.contains($0.id) }
    }

    private func add(to playlist: UserPlaylist) {
        let existing = Set(playlist.entries.map(\.trackID))
        let newTracks = tracks.filter { !existing.contains($0.id) }
        if newTracks.count < tracks.count {
            duplicatePrompt = DuplicatePrompt(playlist: playlist, newTracks: newTracks)
            return
        }
        library.addTracks(tracks, to: playlist)
        toasts.show(tracks.count == 1 ? "Zu „\(playlist.name)“ hinzugefügt" : "\(KlangFormat.trackCount(tracks.count)) zu „\(playlist.name)“ hinzugefügt", symbol: "text.badge.plus")
        dismiss()
    }
}
