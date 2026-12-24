import SwiftUI
import TraceoKit

/// Publier ou rendre privée une randonnée (B-01 à B-03), depuis sa fiche ou « Mes enregistrements ».
struct Publishing: Identifiable, Equatable {
    let id: String
    let title: String
    /// `nil` : pas encore lue.
    let description: String?
    let isMine: Bool
}

enum PublishingProblem: Error {
    /// Publier sans les dernières modifications montrerait une autre trace que celle de l'écran.
    case unsavedTrack
}

private struct PublishSheet: View {
    let hike: Publishing
    let model: MapModel
    let onDone: () -> Void
    @Environment(Session.self) private var session
    @State private var text: String
    @State private var isReady: Bool
    @State private var problem: String?

    init(hike: Publishing, model: MapModel, onDone: @escaping () -> Void) {
        (self.hike, self.model, self.onDone) = (hike, model, onDone)
        _text = State(initialValue: hike.description ?? "")
        _isReady = State(initialValue: hike.description != nil)
    }

    var body: some View {
        FormSheet(title: "Publier la randonnée", confirm: "Publier", isValid: isReady && !text.isBlank) {
            try await model.publish(hike.id, description: text.trimmed)
            onDone()
        } fields: {
            Section {
                if isReady {
                    TextField("Description (obligatoire)", text: $text, axis: .vertical).lineLimit(4...12)
                } else if let problem {
                    Text(problem)
                    Button("Réessayer") { Task { await load() } }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            } header: {
                Text(hike.title)
            } footer: {
                Text("Tout le monde pourra voir sa trace, ses étapes avec leurs notes, ses bivouacs, même les nouveaux, et votre pseudo. Vos modifications seront publiques aussitôt.")
            }
        }
        .task { if !isReady { await load() } }
    }

    private func load() async {
        problem = nil
        do {
            text = try await session.guarded { try await $0.openHike(hike.id) }.hike.description
            isReady = true
        } catch {
            if !Task.isCancelled { problem = message(for: error) }
        }
    }
}

/// Feuille de publication et confirmation du retour en privé.
struct PublishingActions: ViewModifier {
    @Binding var published: Publishing?
    @Binding var unpublished: Publishing?
    let model: MapModel
    var onDone: () -> Void = {}
    @State private var problem: String?

    func body(content: Content) -> some View {
        content
            .sheet(item: $published) { PublishSheet(hike: $0, model: model, onDone: onDone) }
            .confirmationDialog("Rendre privée la randonnée « \(unpublished?.title ?? "") » ?", isPresented: Binding { unpublished != nil } set: { if !$0 { unpublished = nil } }, titleVisibility: .visible, presenting: unpublished) { hike in
                Button("Rendre privée") {
                    Task { do { try await model.unpublish(hike.id); onDone() } catch { problem = message(for: error) } }
                }
            } message: { hike in
                Text(hike.isMine
                    ? "Elle ne sera plus visible des autres. Elle disparaît de leurs favoris tant qu'elle est privée. Vous pourrez la publier à nouveau."
                    : "Elle ne sera plus visible des autres. Elle disparaît de leurs favoris tant qu'elle est privée. Seul son auteur pourra la publier à nouveau.")
            }
            .alert("Changement impossible", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
                Button("OK") {}
            } message: {
                Text(problem ?? "")
            }
    }
}
