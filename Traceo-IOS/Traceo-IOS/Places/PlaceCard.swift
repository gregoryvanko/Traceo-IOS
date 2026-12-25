import SwiftUI
import TraceoKit

/// Bivouac ou POI ouvert sur la carte : en lecture, avec un seul bouton pour le modifier.
struct PlaceCard: View {
    let focus: PlaceFocus
    let model: MapModel
    /// Hauteur au plus, en bas de l'iPhone ; `nil` : panneau latéral, qui prend toute la hauteur.
    var maxHeight: Double?

    var body: some View {
        VStack(spacing: 0) {
            header
            if maxHeight == nil {
                ScrollView { details }.scrollBounceBehavior(.basedOnSize)
            } else {
                ViewThatFits(in: .vertical) {
                    details
                    ScrollView { details }
                }
            }
        }
        .frame(maxHeight: maxHeight.map { CGFloat($0) } ?? .infinity)
        .fixedSize(horizontal: false, vertical: maxHeight != nil)
        .clipShape(.rect(cornerRadius: 24))
        .glassEffect(in: .rect(cornerRadius: 24))
    }

    private var details: some View {
        PlaceDetails(focus: focus).padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16)
    }

    private var header: some View {
        HStack(spacing: 0) {
            Image(uiImage: MarkerArt.image(for: [.place(focus.place)])).accessibilityHidden(true).padding(.trailing, 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(focus.place.displayName).font(.headline).lineLimit(2)
                HStack(spacing: 8) {
                    Text([focus.place.kind.label, focus.place.elevation.map(Figures.meters)].compactMap(\.self).joined(separator: " · "))
                    RatingBadge(summary: focus.reviews.summary)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let sheet = focus.sheet, model.canChange(focus) { menu(sheet) }
            Button("Fermer", systemImage: "xmark") { model.closePlace() }
                .keyboardShortcut(.cancelAction)
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 10)
    }

    private func menu(_ sheet: PlaceSheet) -> some View {
        // Déplacé ou supprimé aussitôt, un bivouac de la trace suivie la changerait sous les pieds du marcheur.
        // Sans réseau, seule la fiche d'un point du serveur se modifie.
        let isKept = focus.keepsEdits, isLocked = isKept || sheet.canEdit && model.isOnFollowedTrack(focus.place)
        return Menu {
            Button(sheet.canEdit || isKept ? "Modifier la fiche" : "Proposer une modification", systemImage: "pencil") { focus.action = .edit(PlaceDraft(sheet.fields)) }
            if !isLocked {
                Button(sheet.canEdit ? "Déplacer sur la carte" : "Demander un déplacement", systemImage: "arrow.up.and.down.and.arrow.left.and.right") { model.startMoving(focus) }
            }
            if !isKept, !sheet.photos.isFull, !focus.isUploading {
                Divider()
                Button("Ajouter une photo", systemImage: "photo") { focus.action = .library }
                if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("Prendre une photo", systemImage: "camera") { focus.action = .camera } }
            }
            if !isLocked {
                Divider()
                Button(sheet.canEdit ? "Supprimer" : "Demander la suppression", systemImage: "trash", role: .destructive) {
                    focus.action = sheet.canEdit ? .deletion : .propose(.init(.delete))
                }
            }
        } label: {
            Image(systemName: "pencil").frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel("Modifier")
    }
}

/// Contenu de la fiche, aussi montré par l'aperçu des enregistrements.
struct PlaceDetails: View {
    let focus: PlaceFocus
    @Environment(Session.self) private var session
    @State private var isWarningShown = false
    @Environment(\.isFollowing) private var isFollowing

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let message = focus.message {
                Label(message.text, systemImage: message.isProblem ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(message.isProblem ? .red : .primary)
            }
            if let sheet = focus.sheet {
                content(sheet)
            } else if focus.isFailing {
                HStack {
                    Text("Fiche impossible à charger.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Réessayer") { Task { await focus.load() } }.bold()
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func content(_ sheet: PlaceSheet) -> some View {
        if let entry = focus.entry { waiting(entry) }
        if let edit = focus.edit { waiting(edit) }
        if !sheet.photos.photos.isEmpty || focus.isUploading { PhotoStrip(focus: focus, photos: sheet.photos.photos) }
        let facts = facts(sheet.fields)
        if !facts.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(facts, id: \.symbol) { fact in
                    Label { Text(fact.text) } icon: { Image(systemName: fact.symbol).foregroundStyle(fact.isYes ? Color.accentColor : .secondary) }
                        .foregroundStyle(fact.isYes ? .primary : .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 10))
                }
            }
        }
        if !sheet.fields.description.isEmpty { Text(sheet.fields.description).textSelection(.enabled) }
        if !sheet.fields.remarks.isEmpty { Text(sheet.fields.remarks).textSelection(.enabled) }
        if sheet.place.queue == nil { origin(sheet) }
        if let usage = usage(sheet) { Text(usage).foregroundStyle(.secondary) }
        ForEach(sheet.requests.filter { !isFollowing || $0.isMine }) { request in row(request) }
        // Pas d'avis sur un POI, ni sur un bivouac pas encore partagé.
        if sheet.place.kind == .bivouac, !sheet.place.isPending, !isFollowing, !sheet.isReadOnly { ReviewSection(model: focus.reviews) }
    }

    @ViewBuilder private func waiting(_ entry: PendingPlace) -> some View {
        if let refusal = entry.refusal {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(message(for: refusal.error))
                    Text("Il reste sur l'appareil : corrigez-le pour qu'il reparte.")
                }
            } icon: { Image(systemName: "exclamationmark.circle.fill") }.foregroundStyle(.red)
        } else {
            Label("Gardé sur cet appareil seulement. Il sera envoyé dès que Traceo répondra ; vous pourrez alors ajouter des photos.", systemImage: "arrow.up.circle.fill")
                .foregroundStyle(Color.accentColor)
        }
    }

    private func waiting(_ edit: PendingEdit) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let refusal = edit.refusal {
                Label("Modification pas envoyée : \(message(for: refusal.error))", systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
            } else {
                Label("Modification gardée sur cet appareil. Elle sera envoyée dès que Traceo répondra.", systemImage: "arrow.up.circle.fill").foregroundStyle(Color.accentColor)
            }
            HStack(spacing: 24) {
                if edit.refusal != nil { Button("Réessayer") { focus.retryEdit() } }
                Button("Annuler la modification") { focus.abandonEdit() }
            }
            .bold()
            .buttonStyle(.borderless)
        }
    }

    // MARK: Origine

    @ViewBuilder private func origin(_ sheet: PlaceSheet) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                LoginLine(text: sheet.place.creator.map { String(localized: "Créé par \($0).") } ?? String(localized: "Créé par un utilisateur supprimé."), login: sheet.place.creator)
                // Tout point partagé, et le bivouac récent d'un autre lu par une randonnée publique.
                if !sheet.place.isPending || sheet.isReadOnly {
                    Button("Ce point est-il vérifié ?", systemImage: "questionmark.circle") { isWarningShown = true }
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 28)
                        .contentShape(.rect)
                        .popover(isPresented: $isWarningShown) {
                            Text("Point proposé par la communauté, non vérifié ; renseignez-vous sur les règles locales.")
                                .font(.subheadline)
                                .foregroundStyle(Color.primary)
                                .frame(width: 260)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(16)
                                .presentationCompactAdaptation(.popover)
                        }
                }
                Spacer(minLength: 0)
                if !sheet.place.isPending, !isFollowing {
                    Group {
                        if sheet.canFavorite { FavoriteButton(item: .place(sheet.place), isOn: Bindable(focus).isFavorite) }
                        ShareLink("Partager", item: session.server.link(to: .place(sheet.place)), subject: Text(sheet.place.displayName), preview: SharePreview(sheet.place.displayName))
                            .labelStyle(.iconOnly)
                    }
                    .font(.body)
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 44, height: 32)
                    .contentShape(.rect)
                }
            }
            if sheet.place.isPending, let date = sheet.communityAt?.formatted(date: .numeric, time: .shortened) {
                Label {
                    Text(sheet.canEdit
                        ? "Pas encore public : vous le modifiez librement jusqu'au \(date). Ensuite, il sera partagé et tout changement sera une demande à l'administrateur."
                        : "Partagé avec la communauté à partir du \(date).")
                } icon: { Image(systemName: "hourglass") }
                    .foregroundStyle(.primary)
            }
        }
        .foregroundStyle(.secondary)
    }

    private func usage(_ sheet: PlaceSheet) -> String? {
        guard sheet.place.kind == .bivouac else { return nil }
        var parts: [String] = []
        if !sheet.hikes.isEmpty { parts.append(String(localized: "Dans mes randonnées : \(sheet.hikes.map(\.title).formatted(.list(type: .and))).")) }
        if sheet.publicHikeCount > 0 { parts.append(String(localized: "Utilisé par \(sheet.publicHikeCount) randonnées publiques d'autres personnes.")) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: Demandes

    private func row(_ request: PlaceRequest) -> some View {
        HStack(spacing: 8) {
            Label(text(request), systemImage: "clock").frame(maxWidth: .infinity, alignment: .leading)
            if request.isMine { Button(.init("Renoncer", defaultValue: "Annuler")) { Task { await focus.cancel(request) } }.accessibilityLabel("Annuler ma demande") }
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.1), in: .rect(cornerRadius: 10))
    }

    private func text(_ request: PlaceRequest) -> LocalizedStringKey {
        switch request.kind {
        case .edit: "Modification proposée, en attente."
        case .move: "Déplacement demandé, en attente."
        case .delete: "Suppression demandée, en attente."
        case .photo: "Retrait d'une photo demandé, en attente."
        }
    }

    // MARK: Attributs

    private struct Fact { let symbol: String, isYes: Bool, text: String }

    /// Ce qui est inconnu n'est pas montré.
    private func facts(_ fields: PlaceFields) -> [Fact] {
        guard fields.kind == .bivouac else { return [] }
        var facts: [Fact] = []
        func add(_ answer: PlaceFields.Answer, _ symbols: (yes: String, no: String), _ texts: (yes: String, no: String)) {
            if answer != .unknown { facts.append(Fact(symbol: answer == .yes ? symbols.yes : symbols.no, isYes: answer == .yes, text: answer == .yes ? texts.yes : texts.no)) }
        }
        add(fields.water, ("drop.fill", "drop"), (String(localized: "Eau proche"), String(localized: "Pas d'eau")))
        add(fields.shelter, ("house.fill", "house.slash"), (String(localized: "Abri"), String(localized: "Pas d'abri")))
        add(fields.flat, ("checkmark.rectangle", "angle"), (String(localized: "Terrain plat"), String(localized: "Pas plat")))
        if let tents = fields.tents {
            facts.append(Fact(symbol: "tent", isYes: tents > 0, text: tents == 0 ? String(localized: "Aucune tente") : String(localized: "\(tents) tentes")))
        }
        return facts
    }
}
