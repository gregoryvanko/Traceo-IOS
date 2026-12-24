import SwiftUI
import TraceoKit

/// Recherche d'un lieu (A-02) : elle part à la validation, sans suggestions pendant la frappe.
struct PlaceSearch: View {
    let model: MapModel
    @State private var text = ""
    @State private var found: [FoundPlace] = []
    @State private var problem: String?
    @State private var search: Task<Void, Never>?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Rechercher un lieu", text: $text)
                    .focused($isFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit(submit)
                if search != nil {
                    ProgressView()
                } else if !text.isEmpty {
                    Button("Effacer", systemImage: "xmark.circle.fill") { text = ""; isFocused = false }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 48)
            if let problem {
                Divider()
                Text(problem).font(.subheadline).foregroundStyle(.secondary).padding(16)
            }
            ForEach(Array(found.enumerated()), id: \.offset) { _, place in
                Divider()
                Button { choose(place) } label: {
                    Text(place.label)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 16)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .glassEffect(in: .rect(cornerRadius: 24))
        .onChange(of: text) {
            problem = nil
            // Une réponse à l'ancien texte ne vaut plus.
            search?.cancel()
            search = nil
            if text.isEmpty {
                found = []
                model.clearFoundPlace()
            }
        }
        .onChange(of: model.moves) {
            problem = nil
            isFocused = false
        }
    }

    private func submit() {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        (found, problem) = ([], nil)
        search?.cancel()
        search = Task {
            let result: Result<[FoundPlace], any Error>
            do { result = .success(try await model.findPlaces(query)) } catch { result = .failure(error) }
            guard !Task.isCancelled else { return }
            search = nil
            switch result {
            case .success(let places) where places.isEmpty: problem = String(localized: "Aucun lieu trouvé.")
            case .success(let places) where places.count == 1: choose(places[0])
            case .success(let places): found = places
            case .failure(let error): problem = message(for: error)
            }
        }
    }

    private func choose(_ place: FoundPlace) {
        found = []
        isFocused = false
        model.show(place)
    }
}
