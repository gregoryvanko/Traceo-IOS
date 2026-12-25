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
        get { followBackground ?? chosenBackground }
        set {
            isBackgroundFailing = false
            if followBackground != nil { return followBackground = newValue }
            chosenBackground = newValue
            defaults.set(newValue.rawValue, forKey: "map.background")
        }
    }
    private var chosenBackground: MapBackground
    /// Fond le temps d'un suivi : la carte de l'appareil d'office.
    private var followBackground: MapBackground?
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
    /// Aide ouverte d'elle-même, la première fois (T-17).
    var help: HelpTopic?

    // MARK: Filtres, gardés d'un lancement à l'autre

    var filter: MapFilter { didSet { defaults.set(filter.rawValue, forKey: "map.filter") } }
    var mineOnly: Bool { didSet { defaults.set(mineOnly, forKey: "map.mineOnly") } }
    var ranges: HikeRanges { didSet { if ranges != oldValue { applyRanges() } } }
    private(set) var rangeProblem: HikeRanges.Problem?
    private var rangeParameters: [String: String] = [:]

    // MARK: Suivi et hors ligne

    /// Randonnée suivie : la carte ne montre plus qu'elle, les bivouacs, les POI et la position (C-20).
    private(set) var following: Following?
    let offline: OfflineLibrary
    /// Enregistrement proposé ou demandé.
    var offlineRequest: OfflineRequest?
    @ObservationIgnored private var isStarted = false

    // MARK: Caméra et position

    private(set) var camera: (id: Int, move: CameraMove)?
    /// Part de la carte recouverte, en plus des marges de l'écran.
    var covered = EdgeInsets()
    /// « Mentions légales » de MapKit sur la dernière ligne de l'écran, à côté de la mention des cartes.
    var hasLowLegalLink = false
    /// Hauteur de la carte de l'élément choisi, en bas de l'écran.
    var cardHeight = 0.0
    private(set) var showsUser = false
    private(set) var center = Coordinate(latitude: 50.5, longitude: 4.6)
    /// Augmente à chaque déplacement fait au doigt.
    private(set) var moves = 0
    /// Barre d'onglets rappelée sur la carte de l'iPhone, jusqu'au prochain toucher de la carte.
    var isMenuShown = false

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
        offline = OfflineLibrary(session: session, userID: userID, network: network)
        let store = offline.store
        tiles = HikingTileProvider(source: VectorTileSource(session: network, saved: { store.tile($0) }) { try await api.vectorTilesURL() })
        rasterTiles = RasterTileProvider(session: network)

        // H-25 : OSM au premier lancement, puis le dernier fond choisi.
        chosenBackground = defaults.string(forKey: "map.background").flatMap(MapBackground.init) ?? .osm
        filter = defaults.string(forKey: "map.filter").flatMap(MapFilter.init) ?? .all
        mineOnly = defaults.bool(forKey: "map.mineOnly")
        ranges = defaults.data(forKey: "map.ranges").flatMap { try? JSONDecoder().decode(HikeRanges.self, from: $0) } ?? HikeRanges()
        segmentMode = defaults.string(forKey: "track.mode").flatMap(Track.Mode.init) ?? .routed
        rangeParameters = (try? ranges.parameters()) ?? [:]
        showsUser = location.isAllowed // C-10 : montrée d'office si l'autorisation est déjà donnée
        location.onChange = { [weak self] in self?.locationAnswered() }
        location.onPosition = { [weak self] in self?.following?.moved(to: $0) }
        location.onLost = { [weak self] in self?.following?.signalLost() }
        offline.isFollowed = { [weak self] in self?.following?.hike.id == $0 }
        offline.onMessage = { [weak self] in self?.notice = $0 }
        offline.pending.onSent = { [weak self] in self?.sent($0, $1) }
        offline.pending.onRefused = { [weak self] entry in
            guard let self else { return }
            notice = String(localized: "« \(entry.place.fields.name) » n'a pas pu être envoyé. Il reste sur l'appareil : ouvrez sa fiche pour le corriger.")
            if placeFocus?.place.id == entry.id { select(PlaceSheet(entry).place, framed: false) }
        }
        offline.edits.onSent = { [weak self] in self?.sent($0, $1) }
        offline.edits.onRefused = { [weak self] edit in
            guard let self else { return }
            notice = String(localized: "La modification de « \(edit.fields.name) » n'a pas pu être envoyée. Elle reste sur l'appareil : ouvrez sa fiche.")
            if let placeFocus, placeFocus.place.id == edit.id { changed(placeFocus, .updated) }
        }
    }

    func backgroundLoaded(_ succeeded: Bool) {
        // Hors de la zone enregistrée, sans réseau : c'est normal, et déjà dit.
        let isFailing = !succeeded && !(background == .vector && following?.pack != nil && !session.connection.isOnline)
        if isBackgroundFailing != isFailing { isBackgroundFailing = isFailing }
    }

    func reloadBackground() {
        isBackgroundFailing = false
        reloads += 1
    }

    // MARK: Zone visible

    var shownHikes: [MapHike] { following != nil ? [] : filter.showsHikes ? hikes.filter { !mineOnly || $0.isMine } : [] }
    /// En suivi, les filtres ne cachent rien.
    var shownPlaces: [Place] {
        let all = offline.pending.list.map { PlaceSheet($0).place } + places.map(offline.edits.apply)
        return following != nil ? all : all.filter { filter.accepts($0.kind) && (!mineOnly || isMine($0)) }
    }
    var isFiltered: Bool { filter != .all || mineOnly || !rangeParameters.isEmpty }
    func isMine(_ place: Place) -> Bool { place.creatorID == userID }

    /// Le crayon de la fiche, pour tout point que le serveur me laisserait modifier ou dont il accepterait une demande.
    func canChange(_ focus: PlaceFocus) -> Bool {
        guard let sheet = focus.sheet else { return false }
        if focus.place.queue != nil { return true }
        guard focus.isCopy else { return !sheet.isReadOnly }
        // Une copie est toujours en lecture seule. Le point récent d'un autre n'accepte rien, sauf un bivouac repris dans ma randonnée.
        return isMine(focus.place) || sheet.isShared() || session.user?.isAdmin == true
            || following?.hike.focus?.opened.hike.isMine == true && isOnFollowedTrack(focus.place)
    }
    func isOnFollowedTrack(_ place: Place) -> Bool { following?.hike.focus?.opened.hike.bivouacs.contains { $0.id == place.id } ?? false }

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
            if following != nil { return await loadPlaces(area.box) }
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
        let saved = following?.pack == nil ? nil : following?.savedPlaces.map(\.place)
        if let saved, !session.connection.isOnline {
            if places != saved { places = saved }
            return
        }
        guard let answer = await load({ try await $0.places(in: box) }) else {
            if let saved, !Task.isCancelled { places = saved }
            return
        }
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

    /// Randonnée dessinée : en suivi, elle reste là quand un point est ouvert.
    var openHike: SelectedHike? { selection?.hike ?? following?.hike }
    var focus: HikeFocus? { openHike?.focus }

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

    /// Randonnée connue par son seul titre.
    func openHike(_ id: String, title: String) { open(SelectedHike(id: id, title: title, isMine: false, line: []), framed: true) }

    func open(_ entry: OfflineLibrary.Entry) {
        open(SelectedHike(id: entry.id, title: entry.pack.title, isMine: hikes.first { $0.id == entry.id }?.isMine ?? false, line: []), framed: true)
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
                await recover(opened)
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

    /// L'app a été fermée avant que le serveur ne reçoive tout : la trace gardée reprend sa place, annulable.
    private func recover(_ opened: OpenedHike) async {
        guard let draft = await offline.drafts.draft(of: opened.hike.id) else { return }
        guard opened.hike.canEdit else { return offline.drafts.remove(opened.hike.id) }
        guard selection?.hikeID == opened.hike.id, let editor = focus?.editor, editor.track == Track(opened.hike) else { return }
        if draft.track == editor.track { return offline.drafts.remove(opened.hike.id) }
        editor.commit(draft.track)
        notice = String(localized: "Vos dernières modifications n'avaient pas été enregistrées : elles sont reprises. Annuler, en édition, revient à la trace du serveur.")
    }

    private func makeEditor(_ opened: OpenedHike) -> TrackEditor {
        let session = session, id = opened.hike.id
        let editor = TrackEditor(opened, service: .init { from, to in
            try await session.guarded { try await $0.route(from: from, to: to) }
        } save: { track in
            try await session.guarded { try await $0.saveTrack(track, ofHike: id, language: Language.current) }
        })
        let drafts = offline.drafts
        editor.onDraft = { [weak editor] track in
            guard let track, let title = editor?.opened.hike.title else { return drafts.remove(id) }
            drafts.keep(TrackDraft(id: id, title: title, track: track))
        }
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

    /// Depuis l'administration : la randonnée peut être ouverte ici.
    func rename(_ id: String, to title: String) async throws {
        let saved = try await session.guarded { try await $0.renameHike(id, to: title) }
        if case .hike(var hike) = selection, hike.id == id {
            hike.title = saved.title
            selection = .hike(hike)
        }
        published(saved)
    }

    /// Point changé ou supprimé par l'administration : la carte et la fiche ouverte se relisent.
    func administered(placeID: String) {
        if let placeFocus, placeFocus.place.id == placeID { Task { await placeFocus.load() } }
        // Un bivouac déplacé ou supprimé change les randonnées qui l'utilisent.
        else if let hike = selection?.hike, hike.focus?.isEditing != true, following == nil { reopen(hike, framed: nil) }
        reload(after: .zero)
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
        let (sheet, isReused, _) = try await session.guarded { try await $0.createPlace(draft.fields, at: point, key: draft.key, forTrack: true) }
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
        selection = following.map { .hike($0.hike) }
    }

    // MARK: Bivouacs et POI

    func select(_ place: Place, framed: Bool) {
        let focus = PlaceFocus(place, session: session, saved: following?.savedPlaces.first { $0.place.id == place.id }, offline: offline, followedID: following?.hike.id)
        notice = nil
        show(focus)
        if framed { move(.point(place.coordinate)) }
        Task { await focus.load() }
    }

    private func show(_ focus: PlaceFocus) {
        opening?.cancel()
        placing = nil
        if following == nil, let hike = selection?.hike { hikeBehind = hike }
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
            try? offline.edits.remove(place.id)
            if let following, place.queue == nil {
                following.forget(place.id)
                Task { await offline.forget(place: place.id, forHike: following.hike.id) }
            }
            if placeFocus === focus { closePlace() }
            return reload(after: .zero)
        }
        if let sheet = focus.sheet { refreshCopy(sheet) }
        if place.queue != nil, placeFocus === focus { selection = .place(place) } // il n'est que sur l'appareil
        guard case .place(let shown) = selection, placeFocus === focus,
              shown.coordinate != place.coordinate || shown.name != place.name || shown.kind != place.kind || shown.isPending != place.isPending || shown.editQueue != place.editQueue else { return }
        selection = .place(place)
        reload(after: .zero)
    }

    /// En suivi, la copie de l'appareil suit ce que je change ou relis : elle le montrera si le réseau se perd.
    private func refreshCopy(_ sheet: PlaceSheet) {
        guard let following, sheet.place.queue == nil else { return }
        following.hike.focus?.update(sheet.place)
        // Ce qui n'est pas envoyé s'ajoute à la copie, sans la changer.
        guard sheet.place.editQueue == nil, let former = following.savedPlaces.first(where: { $0.place.id == sheet.place.id }),
              former.fields != sheet.fields || former.place.coordinate != sheet.place.coordinate else { return }
        following.keep(sheet)
        Task { await offline.keep(sheet, forHike: following.hike.id) }
    }

    /// Revient à la randonnée d'où l'on venait, relue : ses bivouacs ont pu changer.
    func closePlace() {
        placing = nil
        if let hikeBehind { reopen(hikeBehind, framed: nil) } else { deselect() }
    }

    func startCreating(_ kind: Place.Kind) {
        notice = nil
        placing = Placing(creating: kind)
        if session.needsHelp(.place) { help = .place }
    }

    func startMoving(_ focus: PlaceFocus) {
        focus.message = nil
        placing = Placing(moving: focus)
        move(.point(focus.place.coordinate))
    }

    func stopPlacing() { placing = nil }

    func create(_ draft: PlaceDraft) async throws {
        guard let point = draft.point else { return }
        if following != nil { return try await createWhileFollowing(draft, at: point) }
        let sheet = try await session.guarded { try await $0.createPlace(draft.fields, at: point, key: draft.key) }.sheet
        // Un filtre ne doit pas cacher le point que l'on vient de créer.
        if !filter.accepts(sheet.place.kind) { filter = .all }
        let focus = PlaceFocus(sheet, session: session)
        focus.message = (String(localized: "Enregistré. Vous pouvez maintenant ajouter des photos."), false)
        show(focus)
        reload(after: .zero)
    }

    /// C-24, C-25 : avec ou sans réseau, la saisie n'est jamais perdue.
    private func createWhileFollowing(_ draft: PlaceDraft, at point: Coordinate) async throws {
        if session.connection.isOnline {
            do {
                let sheet = try await session.guarded { try await $0.createPlace(draft.fields, at: point, key: draft.key) }.sheet
                placing = nil
                notice = String(localized: "« \(sheet.place.name) » est enregistré.")
                following?.keep(sheet)
                await offline.keep(sheet, forHike: following?.hike.id)
                return reload(after: .zero)
            } catch where PendingPlaces.isTemporary(error) && !(error is CancellationError) {}
        }
        if let near = PendingPlaces.near(point, draft.fields.kind, among: shownPlaces) { throw APIError.tooClose(name: near.name) }
        try offline.pending.add(draft.fields, at: point, key: draft.key, creator: session.user?.login, hikeID: following?.hike.id)
        placing = nil
        notice = String(localized: "Gardé sur l'appareil. Il sera envoyé dès que Traceo répondra.")
        Task { await offline.pending.sync() }
    }

    private func sent(_ entry: PendingPlace, _ sheet: PlaceSheet) {
        notice = String(localized: "« \(sheet.place.name) » est envoyé.")
        places.append(sheet.place)
        if following?.hike.id == entry.hikeID { following?.keep(sheet) }
        if placeFocus?.place.id == entry.id { select(sheet.place, framed: false) }
        Task { await offline.keep(sheet, forHike: entry.hikeID) }
        reload()
    }

    /// Modification faite sans réseau, reçue par le serveur.
    private func sent(_ edit: PendingEdit, _ outcome: PendingEdits.Outcome) {
        switch outcome {
        case .saved(let sheet):
            notice = String(localized: "La modification de « \(sheet.place.name) » est envoyée.")
            if let index = places.firstIndex(where: { $0.id == edit.id }) { places[index] = sheet.place }
            if following?.hike.id == edit.hikeID {
                following?.keep(sheet)
                following?.hike.focus?.update(sheet.place)
            }
            Task { await offline.keep(sheet, forHike: edit.hikeID) }
        case .proposed:
            notice = String(localized: "La modification de « \(edit.fields.name) » est envoyée à l'administrateur, qui décidera.")
            // Rien n'est changé avant sa décision : la trace reprend le nom d'avant.
            if following?.hike.id == edit.hikeID, let former = following?.savedPlaces.first(where: { $0.place.id == edit.id }) { following?.hike.focus?.update(former.place) }
        case .gone:
            notice = String(localized: "« \(edit.fields.name) » n'existe plus : sa modification est abandonnée.")
        }
        if let placeFocus, placeFocus.place.id == edit.id { Task { await placeFocus.load() } }
        reload()
    }

    // MARK: Suivre une randonnée

    /// Au lancement : la randonnée suivie se rouvre, carte laissée où elle était.
    func start() async {
        guard !isStarted else { return }
        isStarted = true
        await offline.load()
        if let memory = FollowMemory.saved {
            if memory.userID != userID { FollowMemory.saved = nil }
            else if let entry = offline.entry(memory.hikeID), await follow(entry.pack, framed: false, distance: memory.distance) {}
            else {
                await session.verify()
                if let opened = try? await session.guarded({ try await $0.openHike(memory.hikeID) }), !opened.profile.points.isEmpty { begin(opened, framed: false, distance: memory.distance) }
            }
        }
        await connected()
        if following == nil, notice == nil, let draft = await offline.drafts.all().first {
            notice = String(localized: "Des modifications de « \(draft.title) » n'ont pas été enregistrées : ouvrez cette randonnée pour les reprendre.")
        }
    }

    /// Traceo répond de nouveau.
    func connected() async {
        await session.verify()
        reload()
        reloadBackground()
        if let placeFocus, placeFocus.isCopy { await placeFocus.load() }
        await offline.sync()
        await offline.check()
    }

    /// Bouton « Suivre » : propose d'abord d'enregistrer la randonnée, ou de la mettre à jour.
    func follow() async {
        guard let hike = selection?.hike, let focus = hike.focus else { return }
        await focus.editor?.flush()
        // Pas encore sur le serveur : on suit ce que l'on voit.
        if let editor = focus.editor, !editor.isSaved { return begin(editor.opened, framed: false) }
        if session.connection.isOnline {
            await offline.check()
            guard selection?.hikeID == hike.id, following == nil else { return }
        }
        let pack = offline.entry(hike.id)?.pack
        if session.connection.isOnline, pack?.status != .ready || pack?.isChanged == true {
            offlineRequest = OfflineRequest(id: hike.id, title: hike.title) { [weak self] in
                Task { await self?.followNow(hike.id) }
            }
        } else {
            await followNow(hike.id)
        }
    }

    private func followNow(_ id: String) async {
        guard let focus = selection?.hike?.focus, focus.opened.hike.id == id else { return }
        if let pack = offline.entry(id)?.pack, pack.status == .ready, await follow(pack, framed: false) { return }
        begin(focus.opened, framed: false)
    }

    /// Faux : la copie est illisible.
    @discardableResult func follow(_ pack: OfflinePack, framed: Bool = true, distance: Double? = nil) async -> Bool {
        guard let (plan, places) = await offline.plan(pack) else { return false }
        begin(OpenedHike(plan.hike), pack: pack, savedPlaces: places, framed: framed, distance: distance)
        if pack.isGone { notice = String(localized: "« \(pack.title) » n'est plus publique ou a été supprimée. Elle sera effacée de l'appareil quand vous la fermerez.") }
        else if pack.status != .ready { notice = String(localized: "Enregistrement incomplet : la carte peut avoir des trous.") }
        return true
    }

    private func begin(_ opened: OpenedHike, pack: OfflinePack? = nil, savedPlaces: [PlaceSheet] = [], framed: Bool, distance: Double? = nil) {
        opening?.cancel()
        loading?.cancel()
        (placing, hikeBehind, foundPlace, notice) = (nil, nil, nil, nil)
        let hike = SelectedHike(id: opened.hike.id, title: opened.hike.title, isMine: opened.hike.isMine, line: [], focus: HikeFocus(opened))
        following = Following(hike, pack: pack, savedPlaces: savedPlaces, userID: userID, distance: distance)
        for bivouac in opened.hike.bivouacs where offline.edits.find(bivouac.id) != nil { hike.focus?.update(offline.edits.apply(to: bivouac)) }
        session.holdsExpiry = true
        if pack != nil {
            followBackground = .vector
            if !savedPlaces.isEmpty { places = savedPlaces.map(\.place) }
        }
        selection = .hike(hike)
        startPosition()
        if framed { frameFocus() }
        reload(after: .zero)
    }

    /// × en suivi. La randonnée reste ouverte, relue sur le serveur s'il répond ; plus lisible, elle est effacée.
    func stopFollowing() async {
        guard let former = following else { return }
        following = nil
        followBackground = nil
        FollowMemory.saved = nil
        location.stop()
        selection = .hike(former.hike)
        let isGone = offline.entry(former.hike.id)?.pack.isGone ?? false
        if isGone {
            deselect()
            await offline.remove(former.hike.id)
            notice = String(localized: "« \(former.hike.title) » a été effacée de l'appareil.")
        }
        await session.verify()
        session.holdsExpiry = false
        guard session.user != nil else { return }
        if !isGone, session.connection.isOnline, selection?.hikeID == former.hike.id { reopen(former.hike, framed: nil) }
        reload(after: .zero)
    }

    /// La copie est plus lisible sur le serveur : fermer l'effacera.
    var isFollowedGone: Bool { following.flatMap { offline.entry($0.hike.id)?.pack.isGone } ?? false }

    private func startPosition() {
        location.start()
        switch location.status {
        case .notDetermined: location.ask()
        case .authorizedWhenInUse, .authorizedAlways: showsUser = true
        default: locationRefused()
        }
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
    var onPosition: (CLLocation) -> Void = { _ in }
    var onLost: () -> Void = {}
    var wasAsked = false
    private var watch: Task<Void, Never>?
    private var lastFix = Date.distantPast
    /// Sans nouvelle position depuis ce délai, la dernière n'est plus sûre.
    private static let staleDelay = 30.0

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

    /// Suivi : la position arrive tant que l'app est à l'écran ; aucun suivi en arrière-plan.
    func start() {
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.startUpdatingLocation()
        watch?.cancel()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self else { return }
                if lastFix.timeIntervalSinceNow < -Self.staleDelay { onLost() }
            }
        }
    }

    func stop() {
        watch?.cancel()
        manager.stopUpdatingLocation()
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in
            lastFix = last.timestamp
            if last.timestamp.timeIntervalSinceNow > -Self.staleDelay { onPosition(last) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Task { @MainActor in onLost() }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Appelé aussi à la création, avant toute réponse.
        guard manager.authorizationStatus != .notDetermined else { return }
        Task { @MainActor in onChange?() }
    }
}
