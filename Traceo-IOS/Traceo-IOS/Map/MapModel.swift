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

enum MapSelection: Equatable {
    /// La trace arrive en deux temps : simplifiée, puis complète.
    case hike(MapHike, HikeTrack?)
    case place(Place)

    var hikeID: String? { if case .hike(let hike, _) = self { hike.id } else { nil } }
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
    private(set) var selection: MapSelection?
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
    /// Hauteur de la carte de l'élément choisi. Estimée avant la première : la caméra part avant qu'elle s'affiche.
    var cardHeight = 90.0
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

    /// `framed` : choisie dans la liste ou un éventail, la randonnée est cadrée en entier.
    func select(_ hike: MapHike, framed: Bool) {
        opening?.cancel()
        selection = .hike(hike, nil)
        func show(_ points: [Coordinate]) {
            guard let box = BoundingBox(around: points) else { return }
            move(framed ? .fit(box, maxZoom: 17) : .center(box))
        }
        if !hike.line.isEmpty { show(hike.line) }
        opening = Task {
            do {
                let track = try await session.guarded { try await $0.track(ofHike: hike.id) }
                guard !Task.isCancelled, selection?.hikeID == hike.id else { return }
                selection = .hike(hike, track)
                if hike.line.isEmpty { show(track.points) }
            } catch {
                guard !Task.isCancelled, selection?.hikeID == hike.id else { return }
                if (error as? APIError)?.code == "HIKE_NOT_FOUND" {
                    selection = nil
                    notice = String(localized: "Cette randonnée n'est plus disponible.")
                    reload()
                } else {
                    notice = message(for: error)
                }
            }
        }
    }

    func select(_ place: Place, framed: Bool) {
        opening?.cancel()
        selection = .place(place)
        if framed { move(.point(place.coordinate)) }
    }

    func deselect() {
        opening?.cancel()
        selection = nil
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
