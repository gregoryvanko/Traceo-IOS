import SwiftUI
import TraceoKit

/// Saisie de la fiche : nouveau point, modification, ou modification à proposer à l'administrateur.
struct PlaceForm: View {
    enum Purpose {
        case creation, edit(PlaceFields), proposal(PlaceFields)
        /// Gardée sur l'appareil jusqu'au retour du réseau.
        case kept(PlaceFields)
    }

    @Bindable var draft: PlaceDraft
    let purpose: Purpose
    let submit: (_ comment: String) async throws -> Void
    @Environment(Session.self) private var session
    @State private var comment = ""
    @State private var delay: String?
    @FocusState private var isNameFocused: Bool
    @Environment(\.isFollowing) private var isFollowing

    private var isCreation: Bool { if case .creation = purpose { true } else { false } }
    private var isProposal: Bool { if case .proposal = purpose { true } else { false } }
    private var hasChanges: Bool {
        switch purpose {
        case .creation: draft.fields != PlaceFields(kind: draft.fields.kind)
        case .edit(let former), .proposal(let former), .kept(let former): draft.fields.differs(from: former)
        }
    }

    var body: some View {
        FormSheet(title: title, confirm: isProposal ? "Proposer" : "Enregistrer", isValid: draft.fields.isValid && (isCreation || hasChanges), hasChanges: hasChanges) {
            try await submit(comment)
        } fields: {
            Section {
                TextField("Nom", text: $draft.fields.name).focused($isNameFocused)
                if draft.fields.kind == .bivouac {
                    TextField("Description (facultative)", text: $draft.fields.description, axis: .vertical).lineLimit(2...10)
                } else if !isCreation {
                    Picker("Type", selection: $draft.fields.kind) {
                        ForEach(Place.Kind.allCases.filter { $0 != .bivouac }, id: \.self) { Text($0.label) }
                    }
                }
                TextField("Remarques (facultatives)", text: $draft.fields.remarks, axis: .vertical).lineLimit(2...10)
            } footer: {
                if isCreation {
                    if isFollowing, !session.connection.isOnline { Text("Hors ligne : il sera gardé sur l'appareil, puis envoyé dès que Traceo répondra.") }
                    else if let delay { Text("Vous seul le verrez pendant \(delay), puis il sera partagé avec la communauté.") }
                    else { Text("Vous seul le voyez d'abord. Il devient ensuite visible de tous, après le délai fixé par votre serveur.") }
                } else if isProposal {
                    Text("Vos changements seront proposés à l'administrateur ; rien ne change avant sa décision.")
                } else if case .kept = purpose {
                    Text("Hors ligne : vos changements sont gardés sur l'appareil, puis envoyés dès que Traceo répondra. Si le point est déjà public, ils deviendront une demande à l'administrateur.")
                }
            }
            if draft.fields.kind == .bivouac {
                Section("Sur place") {
                    answer("Eau à proximité", $draft.fields.water)
                    answer("Abri", $draft.fields.shelter)
                    answer("Terrain plat", $draft.fields.flat)
                    NumberField(title: "Capacité (tentes)", range: PlaceFields.tentCounts, value: $draft.fields.tents)
                }
            }
            Section {
                NumberField(title: "Altitude (m)", range: PlaceFields.elevations, value: $draft.fields.elevation)
            } footer: {
                Text(isCreation ? "Laissée vide, elle est calculée d'après le sentier le plus proche." : "Elle est recalculée à chaque déplacement du point.")
            }
            if isProposal { Section { TextField("Commentaire (facultatif)", text: $comment, axis: .vertical).lineLimit(2...6) } }
        }
        .onAppear { if isCreation, draft.fields.name.isEmpty { isNameFocused = true } }
        .task {
            guard isCreation, let hours = try? await session.guarded({ try await $0.legal() }).placeDelayHours else { return }
            // Jours entiers à partir de deux, comme sur le web.
            let units: Set<Duration.UnitsFormatStyle.Unit> = hours >= 48 && hours % 24 == 0 ? [.days] : [.hours]
            delay = Duration.seconds(hours * 3600).formatted(.units(allowed: units, width: .wide))
        }
    }

    private var title: LocalizedStringKey {
        if isProposal { return "Votre proposition" }
        guard isCreation else { return "Modifier la fiche" }
        return switch draft.fields.kind {
        case .bivouac: "Nouveau bivouac"
        case .water: "Nouveau point d'eau"
        case .viewpoint: "Nouveau point de vue"
        case .danger: "Nouveau danger"
        }
    }

    private func answer(_ title: LocalizedStringKey, _ value: Binding<PlaceFields.Answer>) -> some View {
        Picker(title, selection: value) {
            Text("Inconnu").tag(PlaceFields.Answer.unknown)
            Text("Oui").tag(PlaceFields.Answer.yes)
            Text("Non").tag(PlaceFields.Answer.no)
        }
    }
}

/// Nombre entier facultatif, pris en compte à chaque frappe.
private struct NumberField: View {
    let title: LocalizedStringKey
    let range: ClosedRange<Int>
    @Binding var value: Int?
    @State private var text = ""

    private var isInvalid: Bool { value.map { !range.contains($0) } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) {
                TextField("–", text: $text)
                    .keyboardType(range.lowerBound < 0 ? .numbersAndPunctuation : .numberPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(title)
            }
            if isInvalid {
                Text("Un nombre entier entre \(range.lowerBound.formatted()) et \(range.upperBound.formatted()).").font(.footnote).foregroundStyle(.red)
            }
        }
        .onAppear { text = value.map(String.init) ?? "" }
        .onChange(of: text) {
            let digits = text.filter { !$0.isWhitespace }
            // Une saisie illisible est hors des bornes, donc signalée.
            value = digits.isEmpty ? nil : Int(digits) ?? .min
        }
    }
}

/// Demande à l'administrateur, avec un commentaire facultatif.
struct ProposalForm: View {
    let proposal: PlaceProposal
    let focus: PlaceFocus
    var onSent: () -> Void = {}
    @State private var comment = ""

    var body: some View {
        FormSheet(title: title, confirm: "Envoyer", isValid: true) {
            try await focus.propose(proposal, comment: comment)
            onSent()
        } fields: {
            Section {
                TextField("Commentaire (facultatif)", text: $comment, axis: .vertical).lineLimit(3...8)
            } footer: {
                Text("L'administrateur décide ; rien ne change avant sa réponse.")
            }
        }
    }

    private var title: LocalizedStringKey {
        switch proposal {
        case .edit: "Votre proposition"
        case .move: "Déplacement"
        case .delete: "Suppression"
        case .photo: "Retrait de la photo"
        }
    }
}

/// Choix de l'endroit : la carte glisse sous la croix.
struct PlacingBar: View {
    let placing: Placing
    let model: MapModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(text, systemImage: placing.kind.symbol).font(.subheadline)
            if let problem = placing.problem { Text(problem).font(.subheadline).foregroundStyle(.red) }
            HStack(spacing: 12) {
                Button { model.stopPlacing() } label: { Text(.init("Renoncer", defaultValue: "Annuler")).frame(maxWidth: .infinity, minHeight: 32) }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                Button {
                    guard let point = model.aim() else { return }
                    Task { if await placing.confirm(point) { model.stopPlacing() } }
                } label: {
                    Group { if placing.isWorking { ProgressView() } else { Text("Placer ici").bold() } }.frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .disabled(placing.isWorking)
        .padding(16)
        .glassEffect(in: .rect(cornerRadius: 24))
    }

    private var text: LocalizedStringKey {
        if case .move = placing.purpose { return "Amenez la croix à la nouvelle position, puis validez." }
        return switch placing.kind {
        case .bivouac: "Amenez la croix à l'endroit du bivouac, puis validez."
        case .water: "Amenez la croix à l'endroit du point d'eau, puis validez."
        case .viewpoint: "Amenez la croix à l'endroit du point de vue, puis validez."
        case .danger: "Amenez la croix à l'endroit du danger, puis validez."
        }
    }
}
