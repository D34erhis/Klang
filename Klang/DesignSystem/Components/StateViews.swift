import SwiftUI
import KlangCore

/// Ladezustand eines Inhalts.
enum LoadState<Value> {
    case idle
    case loading
    case loaded(Value)
    case failed(String)

    var value: Value? {
        if case .loaded(let value) = self { return value }
        return nil
    }

    var isLoading: Bool {
        switch self {
        case .idle, .loading: return true
        default: return false
        }
    }

    var errorMessage: String? {
        if case .failed(let message) = self { return message }
        return nil
    }
}

extension LoadState {
    /// Führt eine Ladeoperation aus und liefert den passenden Zustand.
    static func run(_ operation: () async throws -> Value) async -> LoadState<Value> {
        do {
            return .loaded(try await operation())
        } catch {
            let klang = KlangError(error)
            if klang.isCancellation { return .idle }
            return .failed(klang.localizedDescription)
        }
    }
}

/// Zentrierter Ladeindikator.
struct LoadingView: View {
    var text: String? = nil

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
            if let text {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 220)
        .padding()
    }
}

/// Fehleransicht mit „Erneut versuchen“.
struct ErrorStateView: View {
    let message: String
    var retry: (() async -> Void)? = nil
    @Environment(AppRouter.self) private var router

    private var needsJamendoKey: Bool {
        message.localizedCaseInsensitiveContains("Jamendo")
    }

    var body: some View {
        ContentUnavailableView {
            Label("Nicht verfügbar", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            if let retry {
                Button {
                    Task { await retry() }
                } label: {
                    Text("Erneut versuchen")
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
            }
            if needsJamendoKey {
                Button("Jamendo einrichten") {
                    router.present(.settings)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 280)
    }
}

/// Inhalt abhängig vom Ladezustand.
struct LoadStateView<Value, Content: View>: View {
    let state: LoadState<Value>
    var retry: (() async -> Void)? = nil
    @ViewBuilder var content: (Value) -> Content

    var body: some View {
        switch state {
        case .idle, .loading:
            LoadingView()
        case .failed(let message):
            ErrorStateView(message: message, retry: retry)
        case .loaded(let value):
            content(value)
        }
    }
}

/// Kompakter Platzhalter für Abschnitte, die noch laden (vermeidet Springen des Layouts).
struct ShelfPlaceholder: View {
    var height: CGFloat = 210
    var circular = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: KlangMetrics.shelfSpacing) {
                ForEach(0..<4, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 8) {
                        Group {
                            if circular {
                                Circle().fill(Color.secondary.opacity(0.15))
                            } else {
                                RoundedRectangle(cornerRadius: KlangMetrics.cardCorner, style: .continuous)
                                    .fill(Color.secondary.opacity(0.15))
                            }
                        }
                        .frame(width: KlangMetrics.cardWidth, height: KlangMetrics.cardWidth)
                        RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.15)).frame(width: 110, height: 10)
                        RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.1)).frame(width: 80, height: 10)
                    }
                }
            }
            .padding(.horizontal, KlangMetrics.horizontalPadding)
        }
        .scrollDisabled(true)
        .frame(height: height)
        .redacted(reason: .placeholder)
        .accessibilityHidden(true)
    }
}

/// Hinweis, wenn keine Internetverbindung besteht.
struct OfflineBanner: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.slash")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Du bist offline")
                    .font(.subheadline.weight(.semibold))
                Text("Geladene und importierte Musik kannst du weiterhin hören.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Öffnen") {
                router.selectedTab = .library
                router.paths[.library] = [.librarySection(.downloaded)]
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(14)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, KlangMetrics.horizontalPadding)
    }
}
