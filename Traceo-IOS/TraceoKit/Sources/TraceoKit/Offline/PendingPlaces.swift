import Foundation
import Observation

/// Bivouac ou POI décrit sur l'appareil : pas encore envoyé, ou ajouté à la copie d'une randonnée suivie.
public struct LocalPlace: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var fields: PlaceFields
    public var latitude: Double
    public var longitude: Double
    public var creatorID: String
    public var creator: String?

    public init(id: String, fields: PlaceFields, at point: Coordinate, creatorID: String, creator: String?) {
        (self.id, self.fields, latitude, longitude, self.creatorID, self.creator) = (id, fields, point.latitude, point.longitude, creatorID, creator)
    }

    /// Point du serveur, gardé avec la randonnée.
    public init(_ sheet: PlaceSheet, creatorID: String) {
        self.init(id: sheet.place.id, fields: sheet.fields, at: sheet.place.coordinate, creatorID: sheet.place.creatorID ?? creatorID, creator: sheet.place.creator)
    }

    public var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
}

/// Point créé sans réseau (C-24), en attente d'envoi.
public struct PendingPlace: Codable, Identifiable, Equatable, Sendable {
    /// Refus du serveur : plus envoyé tant que le point n'est pas modifié.
    public struct Refusal: Codable, Equatable, Sendable {
        public let code: String
        /// COM-10 : nom du point trop proche ; `nil` s'il est caché ou sans objet.
        public let near: String?

        init(_ error: APIError) {
            if case .tooClose(let name) = error { (code, near) = ("PLACE_TOO_CLOSE", name) } else { (code, near) = (error.code ?? "", nil) }
        }
        public var error: APIError { code == "PLACE_TOO_CLOSE" ? .tooClose(name: near) : .server(status: 400, code: code, retryAfter: nil) }
    }

    /// Envoyé avec le point : une réponse perdue ne crée pas de doublon.
    public let key: UUID
    public internal(set) var place: LocalPlace
    /// Randonnée suivie à la création.
    public let hikeID: String?
    /// Change à chaque modification.
    var revision = 1
    var isEdited = false
    public internal(set) var refusal: Refusal?
    public var id: String { place.id }

    /// Jamais envoyé à l'API.
    public static func isLocal(_ id: String) -> Bool { id.hasPrefix("local-") }
}

/// Points créés sans réseau : gardés sur l'appareil, puis envoyés dès que Traceo répond. Port de
/// public/js/pending-places.js. Un point n'est effacé que créé sur le serveur, supprimé par l'utilisateur ou
/// par `clear`.
@MainActor @Observable public final class PendingPlaces {
    public typealias Sent = (sheet: PlaceSheet, isKnown: Bool)
    /// Appels au serveur, remplaçables dans les tests.
    public struct Service {
        let create: (PlaceFields, Coordinate, UUID) async throws -> Sent
        /// Point déjà créé par un envoi dont la réponse s'est perdue, puis modifié ici.
        let update: (PlaceSheet, PlaceFields, Coordinate) async throws -> PlaceSheet
        var retryDelay = Duration.seconds(60)

        public init(create: @escaping (PlaceFields, Coordinate, UUID) async throws -> Sent, update: @escaping (PlaceSheet, PlaceFields, Coordinate) async throws -> PlaceSheet) {
            (self.create, self.update) = (create, update)
        }
    }

    public static let minDistance = 50.0

    private var all: [PendingPlace]
    /// Compte dont on montre et envoie les points.
    public var userID: String?
    public var list: [PendingPlace] { all.filter { $0.place.creatorID == userID } }

    @ObservationIgnored private let file: URL
    @ObservationIgnored private let service: Service
    @ObservationIgnored private let isOnline: () -> Bool
    @ObservationIgnored public var onSent: (PendingPlace, PlaceSheet) -> Void = { _, _ in }
    @ObservationIgnored public var onRefused: (PendingPlace) -> Void = { _ in }
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var isAskedAgain = false

    public init(file: URL, service: Service, isOnline: @escaping () -> Bool) {
        (self.file, self.service, self.isOnline) = (file, service, isOnline)
        all = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([PendingPlace].self, from: $0) } ?? []
    }

    /// Échoue si l'appareil refuse d'écrire : rien ne doit être dit « gardé » sans l'être.
    private func write(_ places: [PendingPlace]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(places).write(to: file, options: .atomic)
        all = places
    }

    public func find(_ id: String) -> PendingPlace? { list.first { $0.id == id } }

    /// Pas de réponse claire de Traceo : coupure, panne, portail Wi-Fi, session expirée. À renvoyer plus tard.
    public static func isTemporary(_ error: any Error) -> Bool {
        switch error {
        case APIError.server(let status, _, _): [401, 408, 429].contains(status) || status >= 500
        case APIError.tooClose: false
        default: true
        }
    }

    /// Point du même type à moins de 50 m parmi ceux que l'appareil connaît : même refus que le serveur (COM-09).
    public static func near(_ point: Coordinate, _ kind: Place.Kind, among places: [Place]) -> Place? {
        places.first { $0.kind == kind && $0.coordinate.distance(to: point) <= minDistance }
    }

    // MARK: Modifications

    @discardableResult public func add(_ fields: PlaceFields, at point: Coordinate, key: UUID, creator: String?, hikeID: String?) throws -> PendingPlace {
        guard let userID else { throw CancellationError() }
        let entry = PendingPlace(key: key, place: LocalPlace(id: "local-\(key.uuidString)", fields: fields, at: point, creatorID: userID, creator: creator), hikeID: hikeID)
        try write(all.filter { $0.key != key } + [entry])
        return entry
    }

    /// Une nouvelle chance après un refus.
    public func update(_ id: String, fields: PlaceFields? = nil, point: Coordinate? = nil) throws {
        try change(id) { entry in
            if let fields { entry.place.fields = fields }
            if let point { (entry.place.latitude, entry.place.longitude) = (point.latitude, point.longitude) }
            entry.revision += 1
            entry.isEdited = true
            entry.refusal = nil
        }
    }

    public func remove(_ id: String) throws { try write(all.filter { $0.id != id }) }

    /// Déconnexion confirmée ou compte supprimé : les points non envoyés de ce compte sont perdus.
    public func clear() {
        retry?.cancel()
        try? write(all.filter { $0.place.creatorID != userID })
    }

    private func change(_ id: String, _ change: (inout PendingPlace) -> Void) throws {
        try write(all.map { entry in
            guard entry.id == id else { return entry }
            var entry = entry
            change(&entry)
            return entry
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
                // Il a pu changer pendant l'envoi des précédents.
                guard let entry = find(id), entry.refusal == nil else { continue }
                guard await send(entry) else {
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

    /// Faux : Traceo ne répond pas, inutile d'essayer les suivants.
    private func send(_ entry: PendingPlace) async -> Bool {
        do {
            var (sheet, isKnown) = try await service.create(entry.place.fields, entry.place.coordinate, entry.key)
            if isKnown, entry.isEdited { sheet = try await service.update(sheet, entry.place.fields, entry.place.coordinate) }
            let latest = find(entry.id)
            // Modifié pendant l'envoi : gardé, le prochain tour envoie la modification.
            if let latest, latest.revision != entry.revision {
                isAskedAgain = true
                return true
            }
            // Supprimé pendant l'envoi : il existe tout de même sur le serveur, on le montre.
            if latest != nil { try? remove(entry.id) }
            onSent(entry, sheet)
        } catch let error as APIError where !Self.isTemporary(error) {
            // Modifié pendant l'envoi : le refus ne le concerne plus.
            guard find(entry.id)?.revision == entry.revision else { return true }
            try? change(entry.id) { $0.refusal = .init(error) }
            if let refused = find(entry.id) { onRefused(refused) }
        } catch {
            return false
        }
        return true
    }
}
