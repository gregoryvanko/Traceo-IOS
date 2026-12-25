import Foundation
import Observation

/// Fiche d'un point du serveur, modifiée sans réseau : en attente d'envoi.
public struct PendingEdit: Codable, Identifiable, Equatable, Sendable {
    /// Identifiant du point sur le serveur.
    public let id: String
    let userID: String
    /// Randonnée suivie : sa copie garde ce que le serveur a accepté.
    public let hikeID: String?
    /// Fiche d'avant : seul ce qui en diffère est envoyé.
    public internal(set) var base: PlaceFields
    public internal(set) var fields: PlaceFields
    /// Pour l'administrateur, si le point est déjà public.
    var comment = ""
    /// Change à chaque modification.
    var revision = 1
    /// Dernière révision partie en demande : une réponse perdue ne doit pas passer pour un refus.
    var proposed: Int?
    public internal(set) var refusal: PendingPlace.Refusal?
}

/// Modifications de fiches faites sans réseau : gardées sur l'appareil, puis envoyées dès que Traceo répond. Un point
/// déjà public ne se modifie pas : le changement devient une demande à l'administrateur.
@MainActor @Observable public final class PendingEdits {
    public enum Outcome: Equatable, Sendable {
        case saved(PlaceSheet), proposed
        /// Le point n'existe plus : la modification est abandonnée.
        case gone
    }
    /// Appels au serveur, remplaçables dans les tests.
    public struct Service {
        let open: (Place.Kind, String) async throws -> PlaceSheet
        let update: (PlaceSheet, PlaceFields) async throws -> PlaceSheet
        let propose: (PlaceSheet, PlaceFields, String) async throws -> Void
        var retryDelay = Duration.seconds(60)

        public init(open: @escaping (Place.Kind, String) async throws -> PlaceSheet, update: @escaping (PlaceSheet, PlaceFields) async throws -> PlaceSheet, propose: @escaping (PlaceSheet, PlaceFields, String) async throws -> Void) {
            (self.open, self.update, self.propose) = (open, update, propose)
        }
    }

    private var all: [PendingEdit]
    /// Compte dont on montre et envoie les modifications.
    public var userID: String?
    public var list: [PendingEdit] { all.filter { $0.userID == userID } }

    @ObservationIgnored private let file: URL
    @ObservationIgnored private let service: Service
    @ObservationIgnored private let isOnline: () -> Bool
    @ObservationIgnored public var onSent: (PendingEdit, Outcome) -> Void = { _, _ in }
    @ObservationIgnored public var onRefused: (PendingEdit) -> Void = { _ in }
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var isAskedAgain = false
    @ObservationIgnored private var sendingID: String?

    public init(file: URL, service: Service, isOnline: @escaping () -> Bool) {
        (self.file, self.service, self.isOnline) = (file, service, isOnline)
        all = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([PendingEdit].self, from: $0) } ?? []
    }

    /// Échoue si l'appareil refuse d'écrire : rien ne doit être dit « gardé » sans l'être.
    private func write(_ edits: [PendingEdit]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(edits).write(to: file, options: .atomic)
        all = edits
    }

    public func find(_ id: String) -> PendingEdit? { list.first { $0.id == id } }

    /// La carte et la fiche montrent ce que l'utilisateur a saisi, pas encore envoyé.
    public func apply(to place: Place) -> Place { find(place.id).map(place.with) ?? place }
    public func apply(to sheet: PlaceSheet) -> PlaceSheet { find(sheet.place.id).map(sheet.with) ?? sheet }

    // MARK: Modifications

    /// `sheet` : la fiche telle que le serveur ou la copie de l'appareil la donne. Une nouvelle saisie remplace la
    /// précédente et lui rend une chance après un refus ; revenir à la fiche d'origine l'annule.
    public func save(_ fields: PlaceFields, of sheet: PlaceSheet, comment: String = "", hikeID: String?) throws {
        guard let userID else { throw CancellationError() }
        let id = sheet.place.id
        var edit = find(id) ?? PendingEdit(id: id, userID: userID, hikeID: hikeID, base: sheet.fields, fields: fields)
        if all.contains(where: { $0.id == id && $0.userID == userID }) { edit.revision += 1 }
        (edit.fields, edit.comment, edit.refusal) = (fields, comment, nil)
        // Pendant l'envoi, le serveur a peut-être déjà la version précédente : le retour en arrière doit partir aussi.
        let isKept = fields.differs(from: edit.base) || sendingID == id
        try write(all.filter { $0.id != id || $0.userID != userID } + (isKept ? [edit] : []))
    }

    public func remove(_ id: String) throws { try write(all.filter { $0.id != id || $0.userID != userID }) }

    /// Nouvel essai demandé après un refus.
    public func resend(_ id: String) throws { try change(id) { $0.refusal = nil } }

    /// Déconnexion confirmée ou compte supprimé.
    public func clear() {
        retry?.cancel()
        try? write(all.filter { $0.userID != userID })
    }

    private func change(_ id: String, _ change: (inout PendingEdit) -> Void) throws {
        try write(all.map { edit in
            guard edit.id == id, edit.userID == userID else { return edit }
            var edit = edit
            change(&edit)
            return edit
        })
    }

    // MARK: Envoi

    /// Un seul envoi à la fois ; une demande arrivée pendant l'envoi relance un tour.
    public func sync() async {
        if let running {
            isAskedAgain = true
            return await running.value
        }
        guard isOnline(), list.contains(where: { $0.refusal == nil }) else { return }
        let task = Task { await run() }
        running = task
        await task.value
        running = nil
    }

    private func run() async {
        retry?.cancel()
        repeat {
            isAskedAgain = false
            for id in list.filter({ $0.refusal == nil }).map(\.id) {
                guard isOnline() else { return }
                guard let edit = find(id), edit.refusal == nil else { continue }
                sendingID = id
                let isAnswered = await send(edit)
                sendingID = nil
                guard isAnswered else {
                    // Traceo semble en ligne mais ne répond pas bien : nouvel essai plus tard.
                    retry = Task { [weak self, delay = service.retryDelay] in
                        try? await Task.sleep(for: delay)
                        if !Task.isCancelled { await self?.sync() }
                    }
                    return
                }
            }
        } while isAskedAgain
    }

    /// Faux : Traceo ne répond pas, inutile d'essayer les suivantes.
    private func send(_ edit: PendingEdit) async -> Bool {
        do {
            let sheet = try await service.open(edit.base.kind, edit.id)
            // Les champs changés par d'autres entre-temps restent.
            let fields = edit.fields.applied(from: edit.base, to: sheet.fields)
            if !fields.differs(from: sheet.fields) {
                finish(edit, .saved(sheet))
            } else if sheet.canEdit {
                finish(edit, .saved(try await service.update(sheet, fields)))
            } else if edit.proposed == edit.revision, sheet.requests.contains(where: { $0.isMine && $0.kind == .edit }) {
                finish(edit, .proposed)
            } else {
                try? change(edit.id) { $0.proposed = edit.revision }
                try await service.propose(sheet, fields, edit.comment)
                finish(edit, .proposed)
            }
        } catch let error as APIError where ["BIVOUAC_NOT_FOUND", "POI_NOT_FOUND"].contains(error.code) {
            try? remove(edit.id)
            onSent(edit, .gone)
        } catch let error as APIError where !PendingPlaces.isTemporary(error) {
            // Modifiée pendant l'envoi : le refus ne la concerne plus.
            guard find(edit.id)?.revision == edit.revision else {
                isAskedAgain = true
                return true
            }
            try? change(edit.id) { $0.refusal = .init(error) }
            if let refused = find(edit.id) { onRefused(refused) }
        } catch {
            return false
        }
        return true
    }

    private func finish(_ edit: PendingEdit, _ outcome: Outcome) {
        if let latest = find(edit.id), latest.revision != edit.revision {
            // Modifiée pendant l'envoi : la suite part au prochain tour, par rapport à ce qui vient de partir.
            try? change(edit.id) { $0.base = edit.fields }
            isAskedAgain = true
            return
        }
        try? remove(edit.id)
        onSent(edit, outcome)
    }
}
