import SwiftUI
import TraceoKit

/// Étoile : pleine, le contenu est dans mes favoris (B-41). Sans confirmation ni message, sauf en cas de panne.
struct FavoriteButton: View {
    let item: SharedItem
    @Binding var isOn: Bool
    @Environment(Session.self) private var session
    @State private var isWorking = false
    @State private var problem: String?

    var body: some View {
        Button(isOn ? "Retirer de mes favoris" : "Ajouter à mes favoris", systemImage: isOn ? "star.fill" : "star", action: toggle)
            .labelStyle(.iconOnly)
            .disabled(isWorking)
            .sensoryFeedback(.selection, trigger: isOn)
            .alert("Favori non enregistré", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
                Button("OK") {}
            } message: {
                Text(problem ?? "")
            }
    }

    private func toggle() {
        let wanted = !isOn
        isOn = wanted
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await session.guarded { try await $0.setFavorite(wanted, item) }
            } catch {
                isOn = !wanted
                problem = message(for: error)
            }
        }
    }
}
