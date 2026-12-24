import Foundation
import Observation

/// Édition d'une randonnée ouverte : historique, calcul des segments (A-12, A-21, T-09) et enregistrement
/// automatique (A-72, le dernier enregistrement gagne).
@MainActor @Observable public final class TrackEditor {
    /// Appels au serveur, remplaçables dans les tests.
    public struct Service {
        let route: (Coordinate, Coordinate) async throws -> [TrackPoint]
        let save: (Track) async throws -> SavedTrack
        var saveDelay = Duration.milliseconds(800)
        var retryDelay = Duration.seconds(5)

        public init(route: @escaping (Coordinate, Coordinate) async throws -> [TrackPoint], save: @escaping (Track) async throws -> SavedTrack) {
            self.route = route
            self.save = save
        }
    }

    public enum SaveState: Sendable { case saved, pending, failed }

    public enum Notice: Sendable {
        case routeNotFound, routingDown, saveFailed
        /// Une randonnée publique doit garder une trace.
        case publicEmpty
        case tooLarge, hikeGone
    }

    public private(set) var opened: OpenedHike
    public private(set) var saveState = SaveState.saved
    /// Le calcul d'itinéraire ne répond pas : il reprend à la demande.
    public private(set) var isRoutingDown = false
    /// À montrer jusqu'à ce que l'utilisateur le ferme ou que la panne cesse.
    public var notice: Notice?
    private var history: TrackHistory

    @ObservationIgnored private let service: Service
    @ObservationIgnored private var bivouacs: [String: Place]
    /// Bivouac supprimé puis recréé par une annulation : son nouvel identifiant.
    @ObservationIgnored private var renewed: [String: String] = [:]
    @ObservationIgnored private var routes: [Track.Leg: Track.Route] = [:]
    @ObservationIgnored private var routing: Set<Track.Leg> = []
    @ObservationIgnored private var isDirty = false
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    /// Après un enregistrement réussi.
    @ObservationIgnored public var onSaved: ((_ bivouacsChanged: Bool) -> Void)?

    /// Copie de l'appareil, tant que le serveur n'a pas tout reçu ; `nil` : plus rien à garder.
    @ObservationIgnored public var onDraft: ((Track?) -> Void)?

    private static let maxParallelRoutes = 3

    public init(_ opened: OpenedHike, service: Service) {
        self.opened = opened
        self.service = service
        bivouacs = Dictionary(opened.hike.bivouacs.map { ($0.id, $0) }) { first, _ in first }
        let track = Track(opened.hike)
        history = TrackHistory(track.snapped(to: bivouacs) { $0 }.linkingPoints())
        if history.current != track { refresh(); scheduleSave() }
        computeRoutes()
    }

    public var track: Track { history.current }
    public var canUndo: Bool { history.canUndo }
    public var canRedo: Bool { history.canRedo }
    public var isSaved: Bool { !isDirty && saving == nil }
    public var canRecompute: Bool { isRoutingDown && !track.pendingLegs.isEmpty }

    // MARK: Modifications

    public func commit(_ next: Track) {
        guard next != track else { return }
        // Le serveur la refuserait : autant le dire avant de poser le point de trop.
        guard next.waypoints.count <= max(Track.maxWaypoints, track.waypoints.count) else { return notice = .tooLarge }
        history.push(next)
        changed()
    }

    public func undo() { history.undo(); changed() }
    public func redo() { history.redo(); changed() }

    private func changed() {
        refresh()
        computeRoutes()
        scheduleSave()
    }

    private func refresh() {
        opened = OpenedHike(opened.hike.with(track.resolved(resolve), bivouacs: Array(bivouacs.values)))
    }

    // MARK: Bivouacs

    private func resolve(_ id: String) -> String {
        var id = id
        for _ in 0..<10 { if let next = renewed[id] { id = next } else { break } }
        return id
    }

    public func bivouac(at index: Int) -> Place? { track.waypoints[index].bivouacID.flatMap { bivouacs[resolve($0)] } }

    /// A-46 : le bivouac d'un autre, ou devenu communautaire, ne se déplace pas.
    public func canMove(_ index: Int) -> Bool { track.waypoints[index].stop != .bivouac || bivouac(at: index)?.canMove ?? true }

    /// A-41 : toucher un bivouac de la carte l'ajoute à la fin.
    public func add(_ place: Place, mode: Track.Mode) {
        remember(place)
        commit(track.adding(place.coordinate, mode: mode, bivouacID: place.id))
    }

    /// Le bivouac créé pour ce point. Le point a pu changer de rang entre-temps : il est retrouvé à sa place.
    public func setBivouac(_ place: Place, at coordinate: Coordinate) {
        guard let index = track.waypoints.firstIndex(where: { $0.coordinate == coordinate && $0.stop != .bivouac }) else { return }
        bivouacs[place.id] = place
        commit(track.setting(.bivouac, at: index, bivouacID: place.id))
    }

    /// Bivouac renommé.
    public func update(_ place: Place) {
        bivouacs[place.id] = place
        refresh()
    }

    private func remember(_ place: Place) { if bivouacs[place.id] == nil { bivouacs[place.id] = place } }

    /// Titre, description ou visibilité enregistrés à part.
    public func update(details hike: Hike) {
        opened = OpenedHike(opened.hike.with(details: hike))
        if isDirty, !hike.isPublic { scheduleSave() }
    }

    // MARK: Calcul des segments

    public func recompute() {
        isRoutingDown = false
        if notice == .routingDown { notice = nil }
        computeRoutes()
    }

    private func computeRoutes() {
        // Résultats déjà connus, après une annulation par exemple.
        var known = track
        for leg in track.pendingLegs { if let route = routes[leg] { known = known.applying(route, to: leg) } }
        if known != track { history.replace(known); refresh() }
        guard !isRoutingDown else { return }
        for leg in known.pendingLegs where routing.count < Self.maxParallelRoutes && !routing.contains(leg) {
            routing.insert(leg)
            Task { await compute(leg) }
        }
    }

    private func compute(_ leg: Track.Leg) async {
        do {
            routes[leg] = .found(try await service.route(leg.from, leg.to))
        } catch let error as APIError where error.code == "ROUTE_NOT_FOUND" {
            routes[leg] = .notFound
            notice = .routeNotFound
        } catch {
            if !isRoutingDown { notice = .routingDown }
            isRoutingDown = true
        }
        routing.remove(leg)
        if let route = routes[leg], case let next = track.applying(route, to: leg), next != track {
            history.replace(next)
            refresh()
            scheduleSave()
        }
        computeRoutes()
    }

    // MARK: Enregistrement

    private func scheduleSave(after delay: Duration? = nil) {
        isDirty = true
        if delay == nil { saveState = .pending }
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: delay ?? service.saveDelay)
            if !Task.isCancelled { await flush() }
        }
    }

    /// Enregistre tout de suite ce qui reste à enregistrer.
    public func flush() async {
        while let saving { await saving.value }
        guard isDirty else { return }
        timer?.cancel()
        let task = Task { await save(); saving = nil }
        saving = task
        await task.value
    }

    /// La randonnée a été supprimée : plus rien à enregistrer.
    public func abandon() {
        timer?.cancel()
        isDirty = false
        saveState = .saved
        onDraft?(nil)
    }

    private func save() async {
        isDirty = false
        onDraft?(track.resolved(resolve))
        do {
            let answer = try await service.save(track.resolved(resolve))
            renewed.merge(answer.created.filter { $0.key != $0.value }) { $1 }
            let former = Set(opened.hike.bivouacs.map(Signature.init))
            for place in answer.hike.bivouacs { bivouacs[place.id] = place }
            if notice == .saveFailed || notice == .publicEmpty { notice = nil }
            refresh()
            let snapped = track.snapped(to: bivouacs, resolve: resolve)
            if snapped != track { commit(snapped) }
            if !isDirty { saveState = .saved; onDraft?(nil) }
            onSaved?(former != Set(opened.hike.bivouacs.map(Signature.init)) || !answer.created.isEmpty)
        } catch {
            let isFirst = saveState != .failed
            isDirty = true
            saveState = .failed
            switch error as? APIError {
            case .server(_, "HIKE_NOT_FOUND", _): notice = .hikeGone; isDirty = false; onDraft?(nil)
            case .server(_, "PUBLISH_WITHOUT_TRACK", _): notice = .publicEmpty
            // Trace refusée : la prochaine modification relancera l'enregistrement.
            case .server(400, _, _), .server(413, _, _): notice = .tooLarge
            // Session expirée : le brouillon attend la reconnexion.
            case .server(401, _, _): isDirty = false
            case .server(403, _, _): isDirty = false; onDraft?(nil)
            default:
                if isFirst { notice = .saveFailed }
                scheduleSave(after: service.retryDelay)
            }
        }
    }

    private struct Signature: Hashable {
        let id: String, name: String, coordinate: Coordinate
        init(_ place: Place) { (id, name, coordinate) = (place.id, place.name, place.coordinate) }
    }
}

/// Réponse d'un enregistrement.
public struct SavedTrack: Decodable, Sendable {
    public let hike: Hike
    /// Identifiants des bivouacs créés, d'après ceux qui ont été envoyés.
    public let created: [String: String]
}
