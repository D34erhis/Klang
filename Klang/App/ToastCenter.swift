import SwiftUI

/// Kurze Bestätigungen im Apple-Stil („Zur Mediathek hinzugefügt“).
@MainActor
@Observable
final class ToastCenter {
    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let symbolName: String
        let isError: Bool
    }

    private(set) var current: Toast?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    func show(_ message: String, symbol: String = "checkmark") {
        present(Toast(message: message, symbolName: symbol, isError: false), duration: 1.6)
    }

    func showError(_ message: String) {
        present(Toast(message: message, symbolName: "exclamationmark.triangle.fill", isError: true), duration: 2.8)
    }

    func dismiss() {
        dismissTask?.cancel()
        current = nil
    }

    private func present(_ toast: Toast, duration: Double) {
        dismissTask?.cancel()
        current = toast
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.current = nil
        }
    }
}

/// Darstellung des Toasts als zentriertes HUD.
struct ToastOverlay: View {
    @Environment(ToastCenter.self) private var toasts

    var body: some View {
        ZStack {
            if let toast = toasts.current {
                VStack(spacing: 12) {
                    Image(systemName: toast.symbolName)
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(toast.isError ? Color.orange : Color.primary)
                        .symbolEffect(.bounce, value: toast.id)
                    Text(toast.message)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 22)
                .frame(minWidth: 160, maxWidth: 240)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 20, y: 8)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
                .id(toast.id)
                .onTapGesture { toasts.dismiss() }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isStaticText)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: toasts.current)
        .allowsHitTesting(toasts.current != nil)
    }
}
