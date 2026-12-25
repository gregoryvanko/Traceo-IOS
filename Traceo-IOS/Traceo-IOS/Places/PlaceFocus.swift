import Observation
import SwiftUI
import TraceoKit

/// Saisie d'un bivouac ou d'un POI, gardée tant que son endroit n'est pas confirmé.
@Observable final class PlaceDraft: Identifiable {
    var fields: PlaceFields
    /// Où créer le point ; `nil` : il existe déjà.
    var point: Coordinate?
    /// Un envoi répété après une panne ne crée pas de doublon.
    @ObservationIgnored let key = UUID()

    init(_ fields: PlaceFields, at point: Coordinate? = nil) { (self.fields, self.point) = (fields, point) }
}

/// Endroit à choisir sur la carte, sous la croix.
@Observable final class Placing {
    enum Purpose { case creation(PlaceDraft), move(PlaceFocus) }
    let kind: Place.Kind
    let purpose: Purpose
    /// Endroit confirmé d'une création : sa fiche s'ouvre.
    var draft: PlaceDraft?
    /// Déplacement à demander à l'administrateur.
    var proposal: PlaceFocus.Proposal?
    fileprivate(set) var isWorking = false
    fileprivate(set) var problem: String?

    init(creating kind: Place.Kind) { (self.kind, purpose) = (kind, .creation(PlaceDraft(PlaceFields(kind: kind)))) }
    init(moving focus: PlaceFocus) { (kind, purpose) = (focus.place.kind, .move(focus)) }

    /// `true` : c'est fini, la croix disparaît.
    func confirm(_ point: Coordinate) async -> Bool {
        problem = nil
        switch purpose {
        case .creation(let draft):
            draft.point = point
            self.draft = draft
            return false
        case .move(let focus) where focus.sheet?.canEdit == true:
            isWorking = true
            defer { isWorking = false }
            do { try await focus.move(to: point) } catch { problem = message(for: error); return false }
            return true
        case .move:
            proposal = .init(.move(point))
            return false
        }
    }
}

/// Bivouac ou POI ouvert : sa fiche, ses photos et ce que l'on en fait.
@Observable final class PlaceFocus {
    struct Proposal: Identifiable {
        let id = UUID()
        let content: PlaceProposal
        init(_ content: PlaceProposal) { self.content = content }
    }
    /// Ce qui s'ouvre par-dessus la fiche.
    enum Action {
        case edit(PlaceDraft), propose(Proposal), deletion, library, camera, viewer(Int)
    }
    enum Change { case updated, deleted, gone }

    /// Ce que le serveur ou l'appareil a donné, sans ma modification en attente.
    private var known: Place
    private var source: PlaceSheet?
    var place: Place { sheet?.place ?? known }
    var sheet: PlaceSheet? { source.map { offline?.edits.apply(to: $0) ?? $0 } }
    /// Dans mes favoris (B-41).
    var isFavorite = false
    let reviews: ReviewsModel
    private(set) var isFailing = false
    /// Fiche relue sur l'appareil, faute de réponse du serveur : ses droits ne sont pas sûrs.
    private(set) var isCopy = false
    private(set) var isUploading = false
    /// Photos déjà reçues, en mémoire seulement.
    private(set) var images: [String: UIImage] = [:]
    var action: Action?
    var message: (text: String, isProblem: Bool)?
    @ObservationIgnored var onChange: (Change) -> Void = { _ in }
    @ObservationIgnored private let session: Session

    /// Fiche gardée avec la randonnée suivie.
    @ObservationIgnored private let saved: PlaceSheet?
    @ObservationIgnored private let offline: OfflineLibrary?
    /// Randonnée suivie : sans réseau, les modifications sont gardées sur l'appareil.
    @ObservationIgnored private let followedID: String?

    init(_ place: Place, session: Session, saved: PlaceSheet? = nil, offline: OfflineLibrary? = nil, followedID: String? = nil) {
        (known, self.session, self.saved, self.offline, self.followedID) = (place, session, saved, offline, followedID)
        reviews = ReviewsModel(.bivouac(place.id), summary: place.reviews)
    }

    /// Point qui vient d'être créé.
    convenience init(_ sheet: PlaceSheet, session: Session) {
        self.init(sheet.place, session: session)
        show(sheet)
    }

    private func show(_ sheet: PlaceSheet, isCopy: Bool = false) {
        self.isCopy = isCopy
        source = sheet
        known = sheet.place
        isFavorite = sheet.isFavorite
        isFailing = false
    }

    private func call<Answer: Sendable>(_ request: (APIClient) async throws -> Answer) async throws -> Answer {
        message = nil
        do {
            return try await session.guarded(request)
        } catch let error as APIError where error.code == "BIVOUAC_NOT_FOUND" || error.code == "POI_NOT_FOUND" {
            onChange(.gone)
            throw error
        }
    }

    /// Point en attente d'envoi : il se modifie sur l'appareil (C-24).
    var entry: PendingPlace? { offline?.pending.find(place.id) }

    /// Montre ce que l'appareil garde du point en attente ; ce qui a changé partira avec lui.
    private func changePending(_ change: (PendingPlaces) throws -> Void) throws {
        guard let offline else { return }
        message = nil
        try change(offline.pending)
        if let entry { show(PlaceSheet(entry)) }
        onChange(.updated)
        Task { await offline.pending.sync() }
    }

    /// Modification de ce point, déjà sur le serveur, en attente d'envoi.
    var edit: PendingEdit? { offline?.edits.find(known.id) }
    /// Une saisie serait gardée sur l'appareil, puis envoyée : pas de réseau, ou une modification attend déjà.
    var keepsEdits: Bool { place.queue == nil && (edit != nil || followedID != nil && (isCopy || !session.connection.isOnline)) }

    private func keep(_ fields: PlaceFields, comment: String = "") throws {
        guard let offline, let source else { return }
        message = nil
        try offline.edits.save(fields, of: source, comment: comment, hikeID: followedID)
        onChange(.updated)
        Task { await offline.edits.sync() }
    }

    func abandonEdit() {
        do { try offline?.edits.remove(known.id) } catch { return message = (Traceo_IOS.message(for: error), true) }
        onChange(.updated)
    }

    func retryEdit() {
        guard let offline else { return }
        do { try offline.edits.resend(known.id) } catch { return message = (Traceo_IOS.message(for: error), true) }
        Task { await offline.edits.sync() }
    }

    func load() async {
        isFailing = false
        if place.queue != nil {
            if let entry { show(PlaceSheet(entry)) }
            return
        }
        if let saved, !session.connection.isOnline { return show(saved, isCopy: true) }
        let place = place
        do {
            show(try await call { try await $0.openPlace(place.kind, place.id) })
            onChange(.updated)
        } catch {
            if Task.isCancelled { return }
            if let saved { show(saved, isCopy: true) } else { isFailing = true }
        }
    }

    // MARK: Modifier, déplacer, supprimer

    func save(_ fields: PlaceFields) async throws {
        guard let sheet, fields.differs(from: sheet.fields) else { return }
        if place.queue != nil { return try changePending { try $0.update(place.id, fields: fields) } }
        if keepsEdits { return try keep(fields) }
        do {
            show(try await call { try await $0.updatePlace(sheet, to: fields) })
        } catch where followedID != nil && PendingPlaces.isTemporary(error) && !(error is CancellationError) {
            return try keep(fields)
        }
        onChange(.updated)
    }

    func move(to point: Coordinate) async throws {
        let place = place
        if place.queue != nil { return try changePending { try $0.update(place.id, point: point) } }
        show(try await call { try await $0.movePlace(place, to: point) })
        onChange(.updated)
    }

    func delete() async {
        let place = place
        do {
            if place.queue != nil { try offline?.pending.remove(place.id) } else { try await call { try await $0.deletePlace(place) } }
            onChange(.deleted)
        } catch {
            message = (Traceo_IOS.message(for: error), true)
        }
    }

    // MARK: Demandes à l'administrateur

    func propose(_ proposal: PlaceProposal, comment: String) async throws {
        let place = place
        do {
            source = source?.with(requests: try await call { try await $0.propose(proposal, on: place, comment: comment) })
        } catch where followedID != nil && PendingPlaces.isTemporary(error) && !(error is CancellationError) {
            guard case .edit(let fields, _) = proposal else { throw error }
            return try keep(fields, comment: comment)
        }
        message = (String(localized: "Demande envoyée à l'administrateur."), false)
    }

    func cancel(_ request: PlaceRequest) async {
        let place = place
        do {
            source = source?.with(requests: try await call { try await $0.cancelRequest(request.id, on: place) })
        } catch {
            // Déjà traitée ou annulée ailleurs : la fiche le montrera.
            if (error as? APIError)?.code == "REQUEST_NOT_FOUND" { return await load() }
            message = (Traceo_IOS.message(for: error), true)
        }
    }

    // MARK: Photos

    func addPhoto(_ data: Data?) async {
        guard !isUploading else { return }
        isUploading = true
        defer { isUploading = false }
        let place = place
        // Réduire une photo prend un instant : pas sur le fil de l'écran.
        guard let data, let jpeg = await Task.detached(operation: { PhotoFile.prepare(data) }).value else {
            return message = (String(localized: "Cette image est illisible."), true)
        }
        do {
            source = source?.with(photos: try await call { try await $0.addPhoto(jpeg, to: place) })
        } catch {
            message = (Traceo_IOS.message(for: error), true)
        }
    }

    func deletePhoto(_ id: String) async throws {
        let place = place
        source = source?.with(photos: try await call { try await $0.deletePhoto(id, of: place) })
        for size in [PlacePhoto.Size.thumb, .full] { images[key(id, size)] = nil }
    }

    func image(_ id: String, _ size: PlacePhoto.Size) -> UIImage? { images[key(id, size)] }
    private func key(_ id: String, _ size: PlacePhoto.Size) -> String { "\(id) \(size.rawValue)" }

    /// `false` : la photo n'a pas pu être reçue.
    func loadImage(_ id: String, _ size: PlacePhoto.Size) async -> Bool {
        let key = key(id, size), place = place
        if images[key] != nil { return true }
        var data = await offline?.photo(id, size)
        if data == nil { data = try? await session.guarded { try await $0.photo(id, of: place, size: size) } }
        guard let data else { return Task.isCancelled }
        guard let image = await UIImage(data: data)?.byPreparingForDisplay() else { return false }
        images[key] = image
        return true
    }
}
