import CoreLocation
import Observation
import SwiftUI
import TraceoKit

/// Fond de carte (A-04). Mêmes noms que dans l'application web.
enum MapBackground: String, CaseIterable {
    case osm, topo, satellite, vector

    var raster: RasterSource? { RasterSource(rawValue: rawValue) }

    var label: LocalizedStringKey {
        switch self {
        case .osm: "OpenStreetMap"
        case .topo: "Topographique (OpenTopoMap)"
        case .satellite: "Satellite (Esri)"
        case .vector: "Randonnée (OpenFreeMap)"
        }
    }

    /// T-03 : mentions demandées par chaque source, toujours visibles.
    var attribution: AttributedString {
        let osm = "© [OpenStreetMap](https://www.openstreetmap.org/copyright)"
        let text = switch self {
        case .osm: "\(osm) contributors"
        case .topo: "\(osm) contributors, SRTM | © [OpenTopoMap](https://opentopomap.org) ([CC-BY-SA](https://creativecommons.org/licenses/by-sa/3.0/))"
        case .satellite: "Powered by [Esri](https://www.esri.com) | Images: Esri, Maxar, Earthstar Geographics, and the GIS User Community | \(osm) contributors"
        case .vector: "[OpenFreeMap](https://openfreemap.org) [© OpenMapTiles](https://www.openmaptiles.org/) Data from [OpenStreetMap](https://www.openstreetmap.org/copyright)"
        }
        return (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }
}

/// Ce que la carte et la liste « Sur la carte » montrent.
enum MapFilter: String, CaseIterable {
    case all, hikes, bivouac, water, viewpoint, danger

    var showsHikes: Bool { self == .all || self == .hikes }
    func accepts(_ kind: Place.Kind) -> Bool { self == .all || rawValue == kind.rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .all: "Tout"
        case .hikes: "Randonnées"
        case .bivouac: "Bivouacs"
        case .water: "Points d'eau"
        case .viewpoint: "Points de vue"
        case .danger: "Dangers"
        }
    }
}

/// Randonnée ouverte. Elle arrive en deux temps : ce que l'on en sait déjà, puis la randonnée complète.
struct SelectedHike: Equatable {
    let id: String
    var title: String
    var isMine: Bool
    /// Trace simplifiée, si la carte la montrait déjà.
    let line: [Coordinate]
    var focus: HikeFocus?
    var isFailing = false

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.title == b.title && a.focus === b.focus && a.isFailing == b.isFailing }
}

enum MapSelection: Equatable {
    case hike(SelectedHike)
    case place(Place)

    var hike: SelectedHike? { if case .hike(let hike) = self { hike } else { nil } }
    var hikeID: String? { hike?.id }
    var placeID: String? { if case .place(let place) = self { place.id } else { nil } }
}

/// Déplacement demandé à la carte.
enum CameraMove {
    /// Cadre la zone en entier, sans dépasser `maxZoom`.
    case fit(BoundingBox, maxZoom: Double)
    /// Centre la zone sans changer le zoom, sauf si elle est plus grande que l'écran.
    case center(BoundingBox)
    /// Centre un point, au zoom 15 au moins.
    case point(Coordinate)
    case user
}

/// État de la carte partagé entre l'écran et la vue MapKit.
@Observable final class MapModel {
    // MARK: Fond

    var background: MapBackground {
        didSet { defaults.set(background.rawValue, forKey: "map.background"); isBackgroundFailing = false }
    }
    /// Source du fond injoignable : la carte garde ce qu'elle montre déjà.
    private(set) var isBackgroundFailing = false
    /// Augmente à chaque demande de rechargement du fond.
    private(set) var reloads = 0
    @ObservationIgnored let tiles: HikingTileProvider
    @ObservationIgnored let rasterTiles: RasterTileProvider

    // MARK: Contenu de la zone visible

    private(set) var hikes: [MapHike] = []
    private(set) var places: [Place] = []
    /// Traces, ou icônes de départ sous le zoom 12.
    private(set) var showsTraces = false
    private(set) var isLoaded = false
    private(set) var isLoadFailing = false
    private(set) var selection: MapSelection? {
        didSet {
            leave(oldValue?.hike)
            if selection?.placeID == nil { placeFocus = nil }
        }
    }
    /// Fiche du bivouac ou du POI choisi.
    private(set) var placeFocus: PlaceFocus?
    /// Endroit en cours de choix, pour un nouveau point ou un déplacement.
    private(set) var placing: Placing?
    /// Randonnée ouverte avant un point : elle revient quand on le ferme.
    @ObservationIgnored private var hikeBehind: SelectedHike?
    private(set) var foundPlace: FoundPlace?
    /// Message passager, effacé quand la carte bouge.
    var notice: String?

    // MARK: Filtres, gardés d'un lancement à l'autre

    var filter: MapFilter { didSet { defaults.set(filter.rawValue, forKey: "map.filter") } }
    var mineOnly: Bool { didSet { defaults.set(mineOnly, forKey: "map.mineOnly") } }
    var ranges: HikeRanges { didSet { if ranges != oldValue { applyRanges() } } }
    private(set) var rangeProblem: HikeRanges.Problem?
    private var rangeParameters: [String: String] = [:]

    // MARK: Caméra et position

    private(set) var camera: (id: Int, move: CameraMove)?
    /// Part de la carte recouverte, en plus des marges de l'écran.
    var covered = EdgeInsets()
    /// Hauteur de la carte de l'élément choisi, en bas de l'écran.
    var cardHeight = 0.0
    private(set) var showsUser = false
    private(set) var center = Coordinate(latitude: 50.5, longitude: 4.6)
    /// Augmente à chaque déplacement fait au doigt.
    private(set) var moves = 0

    @ObservationIgnored let userID: String
    @ObservationIgnored private let session: Session
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let location = LocationAccess()
    @ObservationIgnored private var area: (box: BoundingBox, zoom: Double)?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var truncated: Set<String> = []

    // MARK: Édition

    /// Mode des nouveaux segments (A-14), gardé d'un lancement à l'autre.
    var segmentMode: Track.Mode { didSet { defaults.set(segmentMode.rawValue, forKey: "track.mode") } }
    /// Endroit visé par le réticule, donné par la vue de carte.
    @ObservationIgnored var aim: () -> Coordinate? = { nil }
    /// Randonnées refermées dont l'enregistrement n'a pas encore réussi.
    @ObservationIgnored private var unsaved: [String: TrackEditor] = [:]

    init(session: Session, userID: String) {
        self.session = session
        self.userID = userID
        let configuration = URLSessionConfiguration.default
        // OpenFreeMap, OSM et OpenTopoMap demandent une application identifiable.
        configuration.httpAdditionalHeaders = ["User-Agent": Session.userAgent]
        configuration.urlCache = URLCache(memoryCapacity: 16_000_000, diskCapacity: 200_000_000)
        configuration.timeoutIntervalForRequest = 20
        let network = URLSession(configuration: configuration)
        // Le serveur choisi donne l'adresse de la source ; les tuiles en viennent directement (C-22).
        let api = session.api
        tiles = HikingTileProvider(source: VectorTileSource(session: network) { try await api.vectorTilesURL() })
        rasterTiles = RasterTileProvider(session: network)

        // H-25 : OSM au premier lancement, puis le dernier fond choisi.
        background = defaults.string(forKey: "map.background").flatMap(MapBackground.init) ?? .osm
        filter = defaults.string(forKey: "map.filter").flatMap(MapFilter.init) ?? .all
        mineOnly = defaults.bool(forKey: "map.mineOnly")
        ranges = defaults.data(forKey: "map.ranges").flatMap { try? JSONDecoder().decode(HikeRanges.self, from: $0) } ?? HikeRanges()
        segmentMode = defaults.string(forKey: "track.mode").flatMap(Track.Mode.init) ?? .routed
        rangeParameters = (try? ranges.parameters()) ?? [:]
        showsUser = location.isAllowed // C-10 : montrée d'office si l'autorisation est déjà donnée
        location.onChange = { [weak self] in self?.locationAnswered() }
    }

    func backgroundLoaded(_ succeeded: Bool) {
        if isBackgroundFailing == succeeded { isBackgroundFailing = !succeeded }
    }

    func reloadBackground() {
        isBackgroundFailing = false
        reloads += 1
    }

    // MARK: Zone visible

    var shownHikes: [MapHike] { filter.showsHikes ? hikes.filter { !mineOnly || $0.isMine } : [] }
    var shownPlaces: [Place] { places.filter { filter.accepts($0.kind) && (!mineOnly || isMine($0)) } }
    var isFiltered: Bool { filter != .all || mineOnly || !rangeParameters.isEmpty }
    func isMine(_ place: Place) -> Bool { place.creatorID == userID }

    /// Pour la recherche limitée à la carte ; `nil` tant qu'elle n'a pas été montrée.
    var visibleArea: BoundingBox? { area?.box }

    func areaChanged(_ box: BoundingBox, center: Coordinate, zoom: Double, byUser: Bool) {
        self.center = center
        if byUser {
            moves += 1
            notice = nil
        }
        guard area?.box != box else { return }
        area = (box, zoom)
        // Sous le seuil, les départs des traces déjà là se montrent aussitôt. Au-dessus, les icônes
        // restent jusqu'à l'arrivée des traces.
        if zoom < MapHike.tracesMinZoom, showsTraces { showsTraces = false }
        reload()
    }

    /// Regroupe les déplacements rapprochés en une seule demande.
    func reload(after delay: Duration = .milliseconds(300)) {
        guard let area else { return }
        loading?.cancel()
        loading = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            async let hikes: Void = loadHikes(area.box, traces: area.zoom >= MapHike.tracesMinZoom)
            async let places: Void = loadPlaces(area.box)
            _ = await (hikes, places)
        }
    }

    private func loadHikes(_ box: BoundingBox, traces: Bool) async {
        let parameters = rangeParameters
        guard let answer = await load({ try await $0.hikes(in: box, ranges: parameters, startsOnly: !traces) }) else { return }
        if hikes != answer.items { hikes = answer.items }
        if showsTraces != traces { showsTraces = traces }
        warn("hikes", answer.isTruncated && traces, String(localized: "Trop de randonnées dans cette zone : zoomez pour voir toutes leurs traces."))
    }

    private func loadPlaces(_ box: BoundingBox) async {
        guard let answer = await load({ try await $0.places(in: box) }) else { return }
        if places != answer.items { places = answer.items }
        warn("places", answer.isTruncated, String(localized: "Trop de bivouacs et de POI dans cette zone : zoomez pour les voir tous."))
    }

    /// Une panne laisse sur la carte ce qui s'y trouve ; la liste le dit.
    private func load<Answer: Sendable>(_ call: (APIClient) async throws -> Answer) async -> Answer? {
        do {
            let answer = try await session.guarded(call)
            guard !Task.isCancelled else { return nil }
            isLoaded = true
            isLoadFailing = false
            return answer
        } catch {
            if !Task.isCancelled { isLoadFailing = true }
            return nil
        }
    }

    /// Prévient une fois, jusqu'à ce que la zone tienne à nouveau dans la limite.
    private func warn(_ kind: String, _ isTruncated: Bool, _ text: String) {
        if !isTruncated { truncated.remove(kind) } else if truncated.insert(kind).inserted { notice = text }
    }

    private func applyRanges() {
        do {
            let parameters = try ranges.parameters()
            rangeProblem = nil
            defaults.set(try? JSONEncoder().encode(ranges), forKey: "map.ranges")
            guard parameters != rangeParameters else { return }
            rangeParameters = parameters
            reload(after: .zero)
        } catch {
            rangeProblem = error // la carte garde les filtres d'avant
        }
    }

    // MARK: Sélection

    var focus: HikeFocus? { selection?.hike?.focus }

    /// `framed` : choisie dans la liste ou un éventail, la randonnée est cadrée en entier.
    func select(_ hike: MapHike, framed: Bool) {
        open(SelectedHike(id: hike.id, title: hike.title, isMine: hike.isMine, line: hike.line), framed: framed)
    }

    /// Depuis « Mes enregistrements » : sa trace n'est pas forcément sur la carte.
    func open(_ hike: HikeSummary, isMine: Bool) {
        open(SelectedHike(id: hike.id, title: hike.title, isMine: isMine, line: []), framed: true)
    }

    /// Élément choisi hors de la carte : enregistrement, résultat, profil.
    func open(_ item: RecordItem) {
        switch item {
        case .hike(let hike, let isMine): open(hike, isMine: isMine)
        case .place(let place, _, _): select(place, framed: true)
        }
    }

    func reopen() {
        if let hike = selection?.hike { reopen(hike, framed: true) }
    }

    private func reopen(_ hike: SelectedHike, framed: Bool?) {
        open(SelectedHike(id: hike.id, title: hike.title, isMine: hike.isMine, line: hike.line), framed: framed)
    }

    /// `framed` : `nil` laisse la carte où elle est.
    private func open(_ hike: SelectedHike, framed: Bool?) {
        opening?.cancel()
        hikeBehind = nil
        // Un ancien message ne parle pas de ce que l'on ouvre.
        if framed != nil { notice = nil }
        selection = .hike(hike)
        func show(_ points: [Coordinate]) {
            guard let framed, let box = BoundingBox(around: points) else { return }
            move(framed ? .fit(box, maxZoom: 17) : .center(box))
        }
        if !hike.line.isEmpty { show(hike.line) }
        opening = Task {
            do {
                // Ce qui restait à enregistrer part d'abord ; en panne, l'édition reprend où elle en était.
                if let editor = unsaved[hike.id] {
                    await editor.flush()
                    guard !Task.isCancelled, selection?.hikeID == hike.id else { return }
                    if !editor.isSaved {
                        unsaved[hike.id] = nil
                        return present(editor.opened, editor: editor, line: hike.line, framed: framed != nil && hike.line.isEmpty)
                    }
                }
                let opened = try await session.guarded { try await $0.openHike(hike.id) }
                guard !Task.isCancelled, selection?.hikeID == hike.id else { return }
                present(opened, line: hike.line, framed: false)
                if hike.line.isEmpty { show(opened.profile.points.map(\.coordinate)) }
            } catch {
                guard !Task.isCancelled, selection?.hikeID == hike.id else { return }
                if (error as? APIError)?.code == "HIKE_NOT_FOUND" {
                    selection = nil
                    notice = String(localized: "Cette randonnée n'est plus disponible.")
                    reload()
                } else {
                    var failed = hike
                    failed.isFailing = true
                    selection = .hike(failed)
                }
            }
        }
    }

    /// Randonnée déjà complète : ouverte, créée ou importée.
    func present(_ opened: OpenedHike, editor: TrackEditor? = nil, line: [Coordinate] = [], framed: Bool = true) {
        opening?.cancel()
        hikeBehind = nil
        let hike = opened.hike
        let focus = HikeFocus(opened, editor: editor ?? (hike.canEdit ? makeEditor(opened) : nil))
        // Sans aucun point, elle s'ouvre en édition (A-26).
        focus.isEditing = hike.canEdit && opened.hike.waypoints.isEmpty
        selection = .hike(SelectedHike(id: hike.id, title: hike.title, isMine: hike.isMine, line: line, focus: focus))
        if framed { frameFocus() }
    }

    private func makeEditor(_ opened: OpenedHike) -> TrackEditor {
        let session = session, id = opened.hike.id
        let editor = TrackEditor(opened, service: .init { from, to in
            try await session.guarded { try await $0.route(from: from, to: to) }
        } save: { track in
            try await session.guarded { try await $0.saveTrack(track, ofHike: id, language: Language.current) }
        })
        editor.onSaved = { [weak self, weak editor] bivouacsChanged in
            guard let self, let editor else { return }
            if bivouacsChanged || unsaved[id] != nil { reload() }
            guard editor.saveState == .saved else { return }
            unsaved[id] = nil
            let title = editor.opened.hike.title
            // Le message de la fermeture n'est plus vrai.
            if notice == unsavedNotice(title) { notice = String(localized: "« \(title) » est enregistrée.") }
        }
        return editor
    }

    /// La randonnée quittée finit de s'enregistrer, même refermée ou en panne.
    private func leave(_ hike: SelectedHike?) {
        guard let hike, let editor = hike.focus?.editor, editor !== selection?.hike?.focus?.editor else { return }
        if editor.isSaved { return reload() }
        unsaved[hike.id] = editor
        if editor.saveState == .failed { notice = unsavedNotice(hike.title) }
        Task { await editor.flush() }
    }

    private func unsavedNotice(_ title: String) -> String {
        String(localized: "« \(title) » n'est pas encore enregistrée : l'envoi reprendra dès que le serveur répondra. Gardez l'app ouverte.")
    }

    /// Avant que l'app ne soit suspendue.
    func saveNow() async {
        await focus?.editor?.flush()
        for editor in unsaved.values { await editor.flush() }
    }

    /// En édition, un bivouac s'ajoute à la fin de la trace (A-41) ; le reste dit seulement ce que c'est.
    func touchedWhileEditing(_ item: MarkerItem) {
        guard let focus, let editor = focus.editor else { return }
        if case .place(let place) = item, place.kind == .bivouac, !place.isPending || (isMine(place) && editor.opened.hike.isMine) {
            focus.target = nil
            editor.add(place, mode: segmentMode)
        } else {
            notice = item.title
        }
    }

    // MARK: Création, titre et suppression

    func create(title: String, description: String) async throws {
        foundPlace = nil
        present(try await session.guarded { try await $0.createHike(title: title, description: description) }, framed: false)
    }

    func updateDetails(title: String, description: String) async throws {
        guard case .hike(var hike) = selection, let editor = hike.focus?.editor else { return }
        let id = hike.id
        let saved = try await session.guarded { try await $0.updateHike(id, title: title, description: description) }
        editor.update(details: saved)
        guard selection?.hikeID == id else { return }
        hike.title = saved.title
        selection = .hike(hike)
    }

    /// B-02 : la trace en attente part d'abord ; en panne, rien n'est publié.
    func publish(_ id: String, description: String) async throws {
        let editor = selection?.hikeID == id ? focus?.editor : unsaved[id]
        if let editor {
            await editor.flush()
            guard editor.isSaved else { throw PublishingProblem.unsavedTrack }
        }
        published(try await session.guarded { try await $0.publishHike(id, description: description) })
        // Depuis la liste, la ligne le montre déjà.
        if selection?.hikeID == id { notice = String(localized: "Randonnée publiée.") }
    }

    func unpublish(_ id: String) async throws {
        published(try await session.guarded { try await $0.unpublishHike(id) })
        if selection?.hikeID == id { notice = String(localized: "Randonnée rendue privée.") }
    }

    private func published(_ hike: Hike) {
        if selection?.hikeID == hike.id { focus?.editor?.update(details: hike) }
        reload()
    }

    func delete(_ id: String) async throws {
        try await session.guarded { try await $0.deleteHike(id) }
        unsaved.removeValue(forKey: id)?.abandon()
        if selection?.hikeID == id {
            focus?.editor?.abandon()
            deselect()
        }
        // Un ancien message parlerait d'une randonnée disparue.
        notice = nil
        hikes.removeAll { $0.id == id }
        reload(after: .zero)
    }

    /// A-41 : le point devient un bivouac, créé d'abord sur le serveur.
    func createBivouac(_ draft: PlaceDraft) async throws {
        guard let editor = focus?.editor, let point = draft.point else { return }
        let (sheet, isReused) = try await session.guarded { try await $0.createPlace(draft.fields, at: point, key: draft.key, forTrack: true) }
        focus?.target = nil
        editor.setBivouac(sheet.place, at: point)
        if isReused { notice = String(localized: "Un bivouac existe déjà à moins de 50 m : « \(sheet.place.displayName) » est repris.") }
        reload()
    }

    /// A-43 : le nom du bivouac est partagé, il s'enregistre à part.
    func rename(_ bivouac: Place, to name: String) async throws {
        guard let editor = focus?.editor else { return }
        editor.update(try await session.guarded { try await $0.renameBivouac(bivouac.id, to: name) })
        reload()
    }

    /// Montre l'étape mise en évidence, ou toute la randonnée si elle ne l'est plus.
    func frameFocus() {
        guard let focus else { return }
        let points = focus.opened.profile.points
        guard let box = BoundingBox(around: (focus.stage.map { Array(points[$0.range]) } ?? points).map(\.coordinate)) else { return }
        move(.fit(box, maxZoom: 17))
    }

    func deselect() {
        opening?.cancel()
        hikeBehind = nil
        selection = nil
    }

    // MARK: Bivouacs et POI

    func select(_ place: Place, framed: Bool) {
        let focus = PlaceFocus(place, session: session)
        notice = nil
        show(focus)
        if framed { move(.point(place.coordinate)) }
        Task { await focus.load() }
    }

    private func show(_ focus: PlaceFocus) {
        opening?.cancel()
        placing = nil
        if let hike = selection?.hike { hikeBehind = hike }
        focus.onChange = { [weak self, weak focus] change in
            if let self, let focus { changed(focus, change) }
        }
        selection = .place(focus.place)
        placeFocus = focus
    }

    private func changed(_ focus: PlaceFocus, _ change: PlaceFocus.Change) {
        let place = focus.place
        if change != .updated {
            if change == .gone { notice = String(localized: "Ce point n'est plus disponible.") }
            places.removeAll { $0.id == place.id }
            if placeFocus === focus { closePlace() }
            return reload(after: .zero)
        }
        guard case .place(let shown) = selection, placeFocus === focus,
              shown.coordinate != place.coordinate || shown.name != place.name || shown.kind != place.kind || shown.isPending != place.isPending else { return }
        selection = .place(place)
        reload(after: .zero)
    }

    /// Revient à la randonnée d'où l'on venait, relue : ses bivouacs ont pu changer.
    func closePlace() {
        placing = nil
        if let hikeBehind { reopen(hikeBehind, framed: nil) } else { deselect() }
    }

    func startCreating(_ kind: Place.Kind) {
        notice = nil
        placing = Placing(creating: kind)
    }

    func startMoving(_ focus: PlaceFocus) {
        focus.message = nil
        placing = Placing(moving: focus)
        move(.point(focus.place.coordinate))
    }

    func stopPlacing() { placing = nil }

    func create(_ draft: PlaceDraft) async throws {
        guard let point = draft.point else { return }
        let sheet = try await session.guarded { try await $0.createPlace(draft.fields, at: point, key: draft.key) }.sheet
        // Un filtre ne doit pas cacher le point que l'on vient de créer.
        if !filter.accepts(sheet.place.kind) { filter = .all }
        let focus = PlaceFocus(sheet, session: session)
        focus.message = (String(localized: "Enregistré. Vous pouvez maintenant ajouter des photos."), false)
        show(focus)
        reload(after: .zero)
    }

    // MARK: Recherche de lieu

    func findPlaces(_ text: String) async throws -> [FoundPlace] {
        let center = center
        return try await session.guarded { try await $0.findPlaces(text, near: center, language: Language.current) }
    }

    /// A-06 : se rendre au lieu ferme la randonnée ouverte.
    func show(_ place: FoundPlace) {
        deselect()
        foundPlace = place
        move(place.area.map { .fit($0, maxZoom: 15) } ?? .point(place.coordinate))
    }

    func clearFoundPlace() { foundPlace = nil }

    // MARK: Position (jamais envoyée ni enregistrée)

    func locate() {
        switch location.status {
        case .notDetermined: location.ask()
        case .authorizedWhenInUse, .authorizedAlways:
            showsUser = true
            move(.user)
        default: locationRefused()
        }
    }

    func locationUnavailable() {
        notice = String(localized: "Votre position n'a pas pu être déterminée. Réessayez dans un instant.")
    }

    private func locationAnswered() {
        let wasAsked = location.wasAsked
        location.wasAsked = false
        showsUser = location.isAllowed
        guard wasAsked else { return }
        if location.isAllowed { move(.user) } else { locationRefused() }
    }

    private func locationRefused() {
        notice = String(localized: "Position refusée : autorisez la localisation pour Traceo dans les Réglages.")
    }

    func move(_ move: CameraMove) { camera = ((camera?.id ?? 0) + 1, move) }
}

/// Autorisation de localisation ; la position elle-même est suivie et dessinée par MapKit.
private final class LocationAccess: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var onChange: (() -> Void)?
    var wasAsked = false

    override init() {
        super.init()
        manager.delegate = self
    }

    var status: CLAuthorizationStatus { manager.authorizationStatus }
    var isAllowed: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }

    func ask() {
        wasAsked = true
        manager.requestWhenInUseAuthorization()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Appelé aussi à la création, avant toute réponse.
        guard manager.authorizationStatus != .notDetermined else { return }
        Task { @MainActor in onChange?() }
    }
}
