import SwiftUI
import TraceoKit

/// Formulaire court dans une feuille : se ferme quand l'enregistrement réussit, sinon dit pourquoi.
struct FormSheet<Fields: View>: View {
    let title: LocalizedStringKey
    let confirm: LocalizedStringKey
    let isValid: Bool
    let submit: () async throws -> Void
    @ViewBuilder let fields: Fields
    @Environment(\.dismiss) private var dismiss
    @State private var isWorking = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                fields
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fermer", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking { ProgressView() } else { Button(confirm, action: run).disabled(!isValid) }
                }
            }
        }
        .interactiveDismissDisabled(isWorking)
        .presentationDetents([.medium, .large])
    }

    private func run() {
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do {
                try await submit()
                dismiss()
            } catch {
                problem = message(for: error)
            }
        }
    }
}

/// A-10 : nouvelle randonnée, ou titre et description d'une randonnée ouverte.
struct HikeDetailsSheet: View {
    let model: MapModel
    /// `nil` : nouvelle randonnée.
    let hike: Hike?
    var onCreated: () -> Void = {}
    @State private var title: String
    @State private var text: String
    @FocusState private var isTitleFocused: Bool

    init(model: MapModel, hike: Hike? = nil, onCreated: @escaping () -> Void = {}) {
        (self.model, self.hike, self.onCreated) = (model, hike, onCreated)
        _title = State(initialValue: hike?.title ?? "")
        _text = State(initialValue: hike?.description ?? "")
    }

    var body: some View {
        FormSheet(title: hike == nil ? "Nouvelle randonnée" : "Titre et description", confirm: hike == nil ? "Créer" : "Enregistrer", isValid: !title.isBlank) {
            if hike == nil {
                try await model.create(title: title.trimmed, description: text.trimmed)
                onCreated()
            } else {
                try await model.updateDetails(title: title.trimmed, description: text.trimmed)
            }
        } fields: {
            TextField("Titre", text: $title).focused($isTitleFocused)
            TextField("Description (facultative)", text: $text, axis: .vertical).lineLimit(3...10)
        }
        .onAppear { if hike == nil { isTitleFocused = true } }
    }
}

/// A-41 : le nom d'un bivouac est obligatoire ; rien n'est créé avant « Enregistrer ».
struct BivouacNameSheet: View {
    let save: (_ name: String, _ description: String) async throws -> Void
    @State private var name = ""
    @State private var text = ""
    @FocusState private var isNameFocused: Bool

    var body: some View {
        FormSheet(title: "Nouveau bivouac", confirm: "Enregistrer", isValid: !name.isBlank) {
            try await save(name.trimmed, text.trimmed)
        } fields: {
            Section {
                TextField("Nom", text: $name).focused($isNameFocused)
                TextField("Description (facultative)", text: $text, axis: .vertical).lineLimit(3...10)
            } footer: {
                Text("Vous seul le voyez d'abord. Il devient ensuite visible de tous, après le délai fixé par votre serveur.")
            }
        }
        .onAppear { isNameFocused = true }
    }
}

/// A-43 : nom et note d'une étape ; le nom de son bivouac, s'il peut encore être changé directement.
struct StageSheet: View {
    let stage: Stage
    let focus: HikeFocus
    let model: MapModel
    @State private var name: String
    @State private var note: String
    @State private var bivouacName: String

    init(stage: Stage, focus: HikeFocus, model: MapModel) {
        (self.stage, self.focus, self.model) = (stage, focus, model)
        _name = State(initialValue: stage.name)
        _note = State(initialValue: stage.note)
        _bivouacName = State(initialValue: stage.bivouac?.name ?? "")
    }

    private var bivouac: Place? { stage.bivouac.flatMap { $0.canMove ? $0 : nil } }

    var body: some View {
        FormSheet(title: "Modifier l'étape", confirm: "Enregistrer", isValid: bivouac == nil || !bivouacName.isBlank) {
            if let bivouac, bivouacName.trimmed != bivouac.name { try await model.rename(bivouac, to: bivouacName.trimmed) }
            let text = Track.StageText(name: name.trimmed, note: note.trimmed)
            focus.edit { $0.settingText(text, ofStage: stage.index) }
        } fields: {
            TextField("Étape \(stage.index + 1)", text: $name).accessibilityLabel("Nom de l'étape")
            TextField("Note (facultative)", text: $note, axis: .vertical).lineLimit(3...10)
            if bivouac != nil {
                Section("Nom du bivouac (partagé avec les randonnées qui l'utilisent)") { TextField("Nom", text: $bivouacName) }
            }
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var isBlank: Bool { trimmed.isEmpty }
}
