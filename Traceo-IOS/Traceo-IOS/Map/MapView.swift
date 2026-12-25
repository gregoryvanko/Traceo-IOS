import MapKit
import SwiftUI
import TraceoKit

/// Centre et zoom, au sens des cartes en tuiles (zoom 14 : un village).
struct MapViewpoint {
    var center: CLLocationCoordinate2D
    var zoom: Double

    /// Au tout premier lancement, la Belgique (A-07).
    static let belgium = MapViewpoint(center: .init(latitude: 50.6, longitude: 4.6), zoom: 7)

    /// La dernière vue, gardée d'un lancement à l'autre.
    static var saved: MapViewpoint? {
        get {
            guard let parts = UserDefaults.standard.array(forKey: "map.view") as? [Double], parts.count == 3,
                  abs(parts[0]) <= 90, abs(parts[1]) <= 180, (0...20).contains(parts[2]) else { return nil }
            return MapViewpoint(center: .init(latitude: parts[0], longitude: parts[1]), zoom: parts[2])
        }
        set {
            if let newValue { UserDefaults.standard.set([newValue.center.latitude, newValue.center.longitude, newValue.zoom], forKey: "map.view") }
        }
    }

    #if DEBUG
    /// Pour les captures : lancer l'app avec « -viewpoint 45.92,6.87,14 ».
    static var launch: MapViewpoint? {
        let parts = UserDefaults.standard.string(forKey: "viewpoint")?.split(separator: ",").compactMap { Double($0) } ?? []
        guard parts.count == 3 else { return nil }
        return MapViewpoint(center: .init(latitude: parts[0], longitude: parts[1]), zoom: parts[2])
    }
    #else
    static let launch: MapViewpoint? = nil
    #endif
}

struct MapView: UIViewRepresentable {
    let model: MapModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> MKMapView {
        let map = ViewpointMapView()
        map.pendingViewpoint = .launch ?? .saved ?? .belgium
        // Les noms sont écrits dans les tuiles : la carte reste au nord et à plat, comme sur le web.
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsCompass = false
        map.pointOfInterestFilter = .excludingAll
        map.overrideUserInterfaceStyle = .light // les fonds sont clairs
        map.cameraZoomRange = MKMapView.CameraZoomRange(minCenterCoordinateDistance: 200)
        context.coordinator.attach(to: map)
        // La barre d'onglets se cache après coup : la croix doit rester au milieu de ce qui est visible.
        map.onInsetsChange = { [weak coordinator = context.coordinator] in coordinator?.insetsChanged() }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) { context.coordinator.update() }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private let model: MapModel
        private var map: MKMapView!
        private var markers: MarkerLayer!
        private var handles: TrackHandles!

        private var hasRendered = false
        private var background: MapBackground?
        private var reloads = 0
        private var backgroundRenderer: MKTileOverlayRenderer?

        private var traces: [String: Trace] = [:]
        private var drawn: DrawnHike?
        private var selectionOverlays: [LineStyle: (points: [[TrackPoint]], line: SelectedTrace)] = [:]
        private var selectionDots: [DotAnnotation] = []
        private var highlight: (points: [[Coordinate]], line: StageHighlight)?
        private var cursorDot: MovingDot?
        private var wayBack: (points: [Coordinate], line: WayBack)?
        private var foundPlace: FoundPlace?
        private var foundDot: DotAnnotation?

        private var cameraID = 0
        private var lastMove: (move: CameraMove, clear: CGRect, date: Date)?
        private var seen: (clear: CGRect, bounds: CGRect) = (.zero, .zero)
        /// Endroit sous la croix pendant un placement, et échelle de la carte.
        private var aimed: (at: CLLocationCoordinate2D, scale: Double)?
        private var settling: Task<Void, Never>?
        private var isCenterStale = false
        /// Carte au repos : où tombe le centre de la caméra dans la vue, et sa distance pour une échelle de 1.
        private var resting: (anchor: CGPoint, distance: Double)?
        private var isAwaitingUser = false
        private var isMovedByUser = false

        /// Ce qui est dessiné de la randonnée ouverte.
        private struct DrawnHike: Equatable {
            let hike: SelectedHike
            let opened: OpenedHike?
            let isEditing: Bool
            static func == (a: Self, b: Self) -> Bool { a.hike.id == b.hike.id && a.opened === b.opened && a.isEditing == b.isEditing }
        }

        private struct Trace {
            let hike: MapHike
            let line: MKPolyline
            let points: [MKMapPoint]
            let dots: [DotAnnotation]
        }

        init(model: MapModel) { self.model = model }

        func attach(to map: MKMapView) {
            self.map = map
            markers = MarkerLayer(map: map)
            handles = TrackHandles(map: map, model: model)
            model.aim = { [weak self] in self?.handles.aim }
            map.delegate = self
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.delegate = self
            map.addGestureRecognizer(tap)
            // Secours si MapKit n'annonce jamais son premier rendu, sans réseau par exemple.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.firstRenderDone()
            }
        }

        func update() {
            showBackground(model.background, reloads: model.reloads)
            showTraces(model.showsTraces ? model.shownHikes : [], selectedID: model.openHike?.id)
            let focus = model.focus, isEditing = focus?.isEditing ?? false
            showHike(model.openHike.map { DrawnHike(hike: $0, opened: focus?.opened, isEditing: isEditing) })
            showHighlight(highlighted(focus))
            clearFrameChanged()
            (map as? ViewpointMapView)?.hasLowLegalLink = model.hasLowLegalLink
            showCursor(model.focus?.cursorPoint?.coordinate)
            showWayBack(model.following)
            showFoundPlace(model.foundPlace)
            let icons = model.showsTraces ? [] : model.shownHikes.filter { $0.id != model.selection?.hikeID }.map(MarkerItem.hike)
            // Les bivouacs de la randonnée ouverte se montrent toujours, même filtrés ou pas encore publics.
            // En édition, ce sont des poignées.
            let used = isEditing ? Set(focus?.opened.hike.bivouacs.map(\.id) ?? []) : []
            let area = model.shownPlaces.filter { !used.contains($0.id) }, known = Set(area.map(\.id))
            let own = isEditing ? [] : (focus?.opened.stages ?? []).compactMap(\.bivouac).filter { !known.contains($0.id) }
            let places = (area + Dictionary(own.map { ($0.id, $0) }) { first, _ in first }.values)
                .filter { $0.id != model.selection?.placeID }.map(MarkerItem.place)
            markers.show(icons + places, selected: { if case .place(let place) = $0 { place } else { nil } }(model.selection))
            if map.showsUserLocation != model.showsUser { map.showsUserLocation = model.showsUser }
            if let camera = model.camera, camera.id != cameraID, map.bounds.width > 0 {
                cameraID = camera.id
                // Après la mise en page de la fiche : la carte doit savoir ce qu'elle recouvre.
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(30))
                    if self?.cameraID == camera.id { self?.perform(camera.move) }
                }
            }
        }

        // MARK: Fond

        // Le fond n'est ajouté qu'après le premier rendu de MapKit : les tuiles livrées plus tôt sont
        // perdues, et la carte garde des trous (mesuré au lot 0, iOS 27.3).
        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) { firstRenderDone() }

        private func firstRenderDone() {
            guard !hasRendered else { return }
            hasRendered = true
            showBackground(model.background, reloads: model.reloads)
        }

        private func showBackground(_ wanted: MapBackground, reloads: Int) {
            guard hasRendered else { return }
            if background == wanted {
                if self.reloads != reloads { backgroundRenderer?.reloadData() }
                self.reloads = reloads
                return
            }
            let former = backgroundRenderer?.overlay
            background = wanted
            self.reloads = reloads
            let onResult: @Sendable (Bool) -> Void = { [weak model] succeeded in
                Task { @MainActor in if model?.background == wanted { model?.backgroundLoaded(succeeded) } }
            }
            let overlay: BackgroundOverlay = if let raster = wanted.raster {
                RasterTileOverlay(provider: model.rasterTiles, source: raster, onResult: onResult)
            } else {
                HikingTileOverlay(provider: model.tiles, language: Language.current, onResult: onResult)
            }
            let renderer = MKTileOverlayRenderer(tileOverlay: overlay)
            backgroundRenderer = renderer
            map.insertOverlay(overlay, at: 0, level: .aboveLabels)
            if let former { map.removeOverlay(former) }
            // Sans réseau, MapKit peut ne demander aucune tuile tant que la carte ne bouge pas (iOS 27.3).
            Task {
                for _ in 0..<10 {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !overlay.wasAsked, backgroundRenderer === renderer else { return }
                    renderer.reloadData()
                }
            }
        }

        // MARK: Traces

        private func showTraces(_ hikes: [MapHike], selectedID: String?) {
            let wanted = Dictionary(hikes.filter { $0.id != selectedID }.map { ($0.id, $0) }) { first, _ in first }
            for (id, trace) in traces where wanted[id] != trace.hike {
                map.removeOverlay(trace.line)
                map.removeAnnotations(trace.dots)
                traces[id] = nil
            }
            for hike in hikes where wanted[hike.id] != nil && traces[hike.id] == nil {
                let points = hike.line.map { MKMapPoint($0.location) }
                let trace = Trace(hike: hike, line: MKPolyline(points: points, count: points.count), points: points, dots: dots(from: hike.line))
                traces[hike.id] = trace
                // Sous la trace choisie.
                if let top = selectionOverlays.values.first?.line { map.insertOverlay(trace.line, below: top) } else { map.addOverlay(trace.line, level: .aboveLabels) }
                map.addAnnotations(trace.dots)
            }
        }

        private func dots(from line: [Coordinate]) -> [DotAnnotation] {
            guard let start = line.first, let finish = line.last else { return [] }
            if start.distance(to: finish) < MapHike.samePlaceMeters { return [DotAnnotation(MarkerArt.image(for: .loop), at: start.location)] }
            return [DotAnnotation(MarkerArt.image(for: .finish), at: finish.location), DotAnnotation(MarkerArt.image(for: .start), at: start.location)]
        }

        private func showHike(_ wanted: DrawnHike?) {
            guard wanted != drawn else { return }
            drawn = wanted
            map.removeAnnotations(selectionDots)
            selectionDots = []
            var lines: [LineStyle: [[TrackPoint]]] = [:]
            if let wanted {
                if let segments = wanted.opened?.hike.segments {
                    for segment in segments where segment.points.count > 1 { lines[LineStyle(segment), default: []].append(segment.points) }
                } else if wanted.hike.line.count > 1 {
                    lines[.solid] = [wanted.hike.line.map { TrackPoint($0) }]
                }
            }
            // Seuls les traits changés sont remplacés, le nouveau avant l'ancien : la trace ne clignote pas.
            for style in LineStyle.allCases {
                let former = selectionOverlays[style]
                guard former?.points != lines[style] else { continue }
                selectionOverlays[style] = lines[style].map { points in
                    let line = SelectedTrace(points.map { MKPolyline(coordinates: $0.map(\.coordinate.location), count: $0.count) })
                    line.style = style
                    map.addOverlay(line, level: .aboveLabels)
                    return (points, line)
                }
                if let former { map.removeOverlay(former.line) }
            }
            guard let wanted, !wanted.isEditing else { return }
            let opened = wanted.opened
            let ends = opened?.stages.filter { $0.stop == .end }.map {
                DotAnnotation(MarkerArt.stageEnd, at: opened!.profile.points[$0.range.upperBound].coordinate.location)
            } ?? []
            selectionDots = ends + dots(from: opened?.profile.points.map(\.coordinate) ?? wanted.hike.line)
            map.addAnnotations(selectionDots)
        }

        /// Segment touché en édition, sinon l'étape mise en évidence (A-44).
        private func highlighted(_ focus: HikeFocus?) -> [[Coordinate]] {
            guard let focus else { return [] }
            if case .segment(let index, _) = focus.target, let segments = focus.editor?.track.segments, segments.indices.contains(index) {
                return [segments[index].points.map(\.coordinate)]
            }
            return focus.stage.map { focus.opened.profile.lines(in: $0.range) } ?? []
        }

        private func showHighlight(_ wanted: [[Coordinate]]) {
            guard wanted != highlight?.points ?? [] else { return }
            if let highlight { map.removeOverlay(highlight.line) }
            highlight = nil
            guard !wanted.isEmpty else { return }
            let line = StageHighlight(wanted.map { MKPolyline(coordinates: $0.map(\.location), count: $0.count) })
            highlight = (wanted, line)
            map.addOverlay(line, level: .aboveLabels)
        }

        /// Endroit touché sur le profil ou sur la trace.
        private func showCursor(_ wanted: Coordinate?) {
            guard let wanted else {
                if let cursorDot { map.removeAnnotation(cursorDot) }
                return cursorDot = nil
            }
            if let cursorDot { return cursorDot.coordinate = wanted.location }
            let dot = MovingDot(at: wanted.location)
            cursorDot = dot
            map.addAnnotation(dot)
        }

        /// Loin de la trace : une ligne vers son point le plus proche (C-13).
        private func showWayBack(_ following: Following?) {
            map.view(for: map.userLocation)?.tintColor = following?.isStale == true ? .systemGray : nil
            let wanted = following.flatMap { following -> [Coordinate]? in
                guard let place = following.place, place.isFar, let position = following.position else { return nil }
                return [position, place.passage.coordinate]
            }
            guard wanted != wayBack?.points else { return }
            let former = wayBack
            wayBack = wanted.map { ($0, WayBack(coordinates: $0.map(\.location), count: $0.count)) }
            if let line = wayBack?.line { map.addOverlay(line, level: .aboveLabels) }
            if let former { map.removeOverlay(former.line) }
        }

        private func showFoundPlace(_ wanted: FoundPlace?) {
            guard wanted != foundPlace else { return }
            foundPlace = wanted
            if let foundDot { map.removeAnnotation(foundDot) }
            foundDot = wanted.map { DotAnnotation(MarkerArt.foundPlace, at: $0.coordinate.location, isAbove: true) }
            if let foundDot { map.addAnnotation(foundDot) }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            if let backgroundRenderer, backgroundRenderer.overlay === overlay { return backgroundRenderer }
            switch overlay {
            case let trace as SelectedTrace:
                let renderer = MKMultiPolylineRenderer(multiPolyline: trace)
                renderer.lineCap = .round
                renderer.lineJoin = .round
                (renderer.strokeColor, renderer.lineWidth, renderer.lineDashPattern) = switch trace.style {
                case .solid: (.traceoBlue, 5, nil)
                case .jump: (.traceoBlue, 5, [2, 9])
                case .pending: (.gray, 4, [8, 8])
                case .notFound: (UIColor(hex: 0xC62828), 4, [2, 8])
                }
                return renderer
            case let stage as StageHighlight:
                let renderer = MKMultiPolylineRenderer(multiPolyline: stage)
                renderer.strokeColor = .traceoInk.withAlphaComponent(0.35)
                renderer.lineWidth = 11
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            case let line as WayBack:
                let renderer = MKPolylineRenderer(polyline: line)
                renderer.strokeColor = UIColor(hex: 0xC62828)
                renderer.lineWidth = 3
                renderer.lineCap = .round
                renderer.lineDashPattern = [2, 8]
                return renderer
            case let leg as FanLeg:
                let renderer = MKPolylineRenderer(polyline: leg)
                renderer.strokeColor = .traceoInk.withAlphaComponent(0.5)
                renderer.lineWidth = 2
                return renderer
            case let line as MKPolyline:
                let isMine = traces.values.first { $0.line === line }?.hike.isMine ?? true
                let renderer = MKPolylineRenderer(polyline: line)
                renderer.strokeColor = (isMine ? UIColor.hikeMine : .hikeOther).withAlphaComponent(0.85)
                renderer.lineWidth = 4
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            default: return MKOverlayRenderer(overlay: overlay)
            }
        }

        // MARK: Icônes

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            switch annotation {
            case let marker as MarkerAnnotation:
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: "marker") ?? MarkerView(annotation: marker, reuseIdentifier: "marker")
                view.annotation = marker
                view.image = MarkerArt.image(for: marker.members, isSelected: marker.isSelected, isFanned: marker.isFanned)
                view.displayPriority = .required
                view.zPriority = marker.isFanned || marker.isSelected ? .max : .defaultUnselected
                markers.style(view, for: marker)
                return view
            case let handle as HandleAnnotation:
                let view = dotView(handle, handle.image, isAbove: false)
                handles.style(view, for: handle)
                return view
            case let dot as DotAnnotation: return dotView(dot, dot.image, isAbove: dot.isAbove)
            case let dot as MovingDot: return dotView(dot, MarkerArt.cursor, isAbove: true)
            default: return nil
            }
        }

        private func dotView(_ dot: any MKAnnotation, _ image: UIImage, isAbove: Bool) -> MKAnnotationView {
            let view = map.dequeueReusableAnnotationView(withIdentifier: "dot") ?? MKAnnotationView(annotation: dot, reuseIdentifier: "dot")
            view.annotation = dot
            view.image = image
            view.isEnabled = false
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = false
            view.displayPriority = .required
            view.zPriority = isAbove ? .max : .min
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: any MKAnnotation) {
            mapView.deselectAnnotation(annotation, animated: false)
            guard let marker = annotation as? MarkerAnnotation, map.isScrollEnabled else { return }
            if model.placing != nil { return aim(at: marker.coordinate) }
            if marker.members.count > 1 {
                if marker.members.count > MarkerLayout.fanLimit { zoomIn(on: marker.members) }
                else if markers.isOpen(marker) { markers.closeFan(animated: true) }
                else { markers.openFan(marker) }
                return
            }
            if model.focus?.isEditing == true { return model.touchedWhileEditing(marker.members[0]) }
            switch marker.members[0] {
            case .hike(let hike): model.select(hike, framed: marker.isFanned)
            case .place(let place): model.select(place, framed: marker.isFanned)
            }
        }

        func insetsChanged() {
            isCenterStale = true
            clearFrameChanged()
        }

        /// Un mouvement tout juste demandé vise le milieu de ce qui est visible à la fin, pas au début.
        private func clearFrameChanged() {
            let clear = clearFrame
            let isNew = seen.clear != clear || seen.bounds != map.bounds
            seen = (clear, map.bounds)
            // Avant tout mouvement : ceux qui suivent ne doivent pas changer l'endroit visé.
            if isNew, model.placing != nil { settleAimLater() }
            handles.update(clear: clear)
            if model.placing == nil { aimed = nil }
            if let last = lastMove, last.clear != clear, last.date.timeIntervalSinceNow > -1 {
                perform(last.move)
            } else if model.placing != nil {
                // La croix garde le même endroit quand la barre du bas change de hauteur ou que l'appareil tourne.
                if let aimed { if isNew { set(center: MKMapPoint(aimed.at), scale: aimed.scale) } }
                else { readAim() }
            }
        }

        private func readAim() { aimed = handles.aim.map { ($0.location, map.mapPointsPerPoint) } }

        /// MapKit ne recale son centre et son échelle qu'après une rotation ou un changement de marges, sans toujours
        /// l'annoncer : une fois l'écran stable, la croix revient exactement sur l'endroit visé.
        private func settleAimLater() {
            settling?.cancel()
            settling = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                for _ in 0..<4 {
                    guard !Task.isCancelled, let self, self.settleAim() else { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                if !Task.isCancelled { self?.settling = nil }
            }
        }

        /// Vrai s'il a fallu bouger la carte.
        private func settleAim() -> Bool {
            guard model.placing != nil, let aimed else { return false }
            if abs(map.mapPointsPerPoint / aimed.scale - 1) > 0.01 {
                set(center: MKMapPoint(aimed.at), scale: aimed.scale, animated: false)
                return true
            }
            let at = map.convert(aimed.at, toPointTo: map), clear = clearFrame
            guard hypot(at.x - clear.midX, at.y - clear.midY) > 1 else { return false }
            let center = map.convert(map.centerCoordinate, toPointTo: map)
            map.setCenter(map.convert(CGPoint(x: center.x + at.x - clear.midX, y: center.y + at.y - clear.midY), toCoordinateFrom: map), animated: false)
            return true
        }

        /// L'endroit touché vient sous la croix.
        private func aim(at point: CLLocationCoordinate2D) {
            let point = Coordinate(latitude: point.latitude, longitude: point.longitude)
            if let box = BoundingBox(around: [point]) { model.move(.center(box)) }
        }

        // MARK: Toucher une trace

        @objc private func tapped(_ gesture: UITapGestureRecognizer) {
            markers.closeFan(animated: true)
            model.isMenuShown = false
            if model.placing != nil { return aim(at: map.convert(gesture.location(in: map), toCoordinateFrom: map)) }
            if model.focus?.isEditing == true { return handles.tapped(at: gesture.location(in: map)) }
            let scale = map.mapPointsPerPoint
            let at = MKMapPoint(map.convert(gesture.location(in: map), toCoordinateFrom: map))
            // Repère centré sur le doigt, en points d'écran.
            let nearest = traces.values.map { trace in
                (trace.hike, MarkerLayout.distance(from: .zero, to: trace.points.map { CGPoint(x: ($0.x - at.x) / scale, y: ($0.y - at.y) / scale) }))
            }.min { $0.1 < $1.1 }
            // La randonnée ouverte passe avant : la toucher montre l'endroit sur son profil.
            if let focus = model.focus {
                let points = focus.opened.profile.points.map { MKMapPoint($0.coordinate.location) }
                func away(_ index: Int) -> Double { hypot(points[index].x - at.x, points[index].y - at.y) }
                let isTouched = focus.opened.profile.lines(in: 0...max(points.count - 1, 0)).contains { line in
                    MarkerLayout.distance(from: .zero, to: line.map { MKMapPoint($0.location) }.map { CGPoint(x: ($0.x - at.x) / scale, y: ($0.y - at.y) / scale) }) <= 16
                }
                focus.cursor = isTouched ? points.indices.min { away($0) < away($1) } : nil
                if isTouched { return }
            }
            if let (hike, distance) = nearest, distance <= 16 { model.select(hike, framed: false) }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if model.focus?.isEditing == true, handles.isHandle(at: touch.location(in: map)) { return true }
            var view = touch.view
            while let current = view, current !== map {
                if current is MKAnnotationView { return false }
                view = current.superview
            }
            return true
        }

        private func isDoubleTap(_ gesture: UIGestureRecognizer) -> Bool { (gesture as? UITapGestureRecognizer)?.numberOfTapsRequired == 2 }

        /// Un double toucher zoome, il ne choisit rien. En édition, deux points posés coup sur coup comptent tous les deux.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            isDoubleTap(other) && model.focus?.isEditing != true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !isDoubleTap(other) || model.focus?.isEditing != true
        }

        // MARK: Zone visible

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            isMovedByUser = mapView.subviews.first?.gestureRecognizers?.contains { [.began, .changed, .ended].contains($0.state) } ?? false
            // Le doigt reprend la main.
            if isMovedByUser {
                if model.isMenuShown { model.isMenuShown = false }
                settling?.cancel()
                settling = nil
            }
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) { markers.zoomChanging() }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            guard mapView.bounds.width > 0, (mapView as? ViewpointMapView)?.isPlaced == true else { return }
            markers.zoomChanged()
            // Tant que le cadre change, l'endroit visé reste celui d'avant.
            if model.placing != nil, settling == nil, seen.bounds == mapView.bounds, seen.clear == clearFrame { readAim() }
            let rect = mapView.visibleMapRect
            let topLeft = rect.origin.coordinate, bottomRight = MKMapPoint(x: rect.maxX, y: rect.maxY).coordinate
            let zoom = mapView.zoom(forScale: mapView.mapPointsPerPoint)
            let center = mapView.centerCoordinate
            MapViewpoint.saved = MapViewpoint(center: center, zoom: min(max(zoom, 0), 20))
            model.areaChanged(
                BoundingBox(west: topLeft.longitude, south: bottomRight.latitude, east: bottomRight.longitude, north: topLeft.latitude),
                center: Coordinate(latitude: center.latitude, longitude: center.longitude), zoom: zoom, byUser: isMovedByUser
            )
        }

        // MARK: Caméra

        /// Partie de la carte que rien ne recouvre.
        private var clearFrame: CGRect {
            let safe = map.safeAreaInsets, covered = model.covered
            // Dans le panneau latéral, une fiche ne prend rien en bas.
            let hasCard = model.placing != nil || model.focus?.isEditing == true || (model.selection != nil && covered.leading == 0)
            let card = hasCard ? model.cardHeight + 8 : 0
            let frame = map.bounds.inset(by: UIEdgeInsets(
                top: safe.top + covered.top, left: safe.left + covered.leading,
                bottom: safe.bottom + covered.bottom + card, right: safe.right + covered.trailing
            )).insetBy(dx: 24, dy: 20)
            return frame.width > 40 && frame.height > 40 ? frame : map.bounds
        }

        private func perform(_ move: CameraMove) {
            isAwaitingUser = false
            lastMove = (move, clearFrame, .now)
            let scale = map.mapPointsPerPoint
            switch move {
            case .fit(let box, let maxZoom):
                let rect = MKMapRect(box)
                set(center: MKMapPoint(x: rect.midX, y: rect.midY), scale: max(scaleFitting(rect), map.scale(forZoom: maxZoom)))
            case .center(let box):
                let rect = MKMapRect(box)
                set(center: MKMapPoint(x: rect.midX, y: rect.midY), scale: max(scale, scaleFitting(rect)))
            case .point(let point):
                set(center: MKMapPoint(point.location), scale: min(scale, map.scale(forZoom: 15)))
            case .user:
                if let location = map.userLocation.location { center(on: location) } else { isAwaitingUser = true }
            }
        }

        private func scaleFitting(_ rect: MKMapRect) -> Double {
            max(rect.width / clearFrame.width, rect.height / clearFrame.height)
        }

        private func set(center: MKMapPoint, scale: Double, animated: Bool = true) {
            if model.placing != nil { aimed = (center.coordinate, scale) }
            let middle = CGPoint(x: clearFrame.midX, y: clearFrame.midY)
            // Le centre de la caméra n'est pas celui de la vue : MapKit tient compte des marges de l'écran.
            if isCenterStale { refreshCenter() }
            let camera = map.camera.copy() as! MKMapCamera
            let from = MKMapPoint(camera.centerCoordinate), shown = MKMapPoint(map.centerCoordinate)
            // Carte en vol : la caméra est déjà celle d'arrivée, mais échelle et conversions sont encore celles du départ.
            if resting == nil || hypot(from.x - shown.x, from.y - shown.y) < map.mapPointsPerPoint {
                resting = (
                    map.convert(camera.centerCoordinate, toPointTo: map),
                    camera.centerCoordinateDistance / map.mapPointsPerPoint / cos(camera.centerCoordinate.latitude * .pi / 180)
                )
            }
            guard let (anchor, distance) = resting else { return }
            let target = MKMapPoint(x: center.x + (anchor.x - middle.x) * scale, y: center.y + (anchor.y - middle.y) * scale).coordinate
            // La distance est en mètres au sol, l'échelle dans une projection qui les étire vers les pôles.
            camera.centerCoordinateDistance = distance * scale * cos(target.latitude * .pi / 180)
            camera.centerCoordinate = target
            map.setCamera(camera, animated: animated && !UIAccessibility.isReduceMotionEnabled)
        }

        /// Quand les marges changent, MapKit garde l'ancien centre jusqu'au mouvement suivant, qui tombe alors à
        /// côté. Deux centrages qui s'annulent le remettent à jour sans que la carte bouge.
        private func refreshCenter() {
            isCenterStale = false
            let center = map.centerCoordinate, before = map.convert(center, toPointTo: map)
            map.setCenter(center, animated: false)
            let after = map.convert(center, toPointTo: map)
            map.setCenter(map.convert(CGPoint(x: 2 * after.x - before.x, y: 2 * after.y - before.y), toCoordinateFrom: map), animated: false)
        }

        /// Groupe trop nombreux pour un éventail : au moins un niveau de plus. Avec des randonnées, pas plus loin
        /// que le zoom où leurs traces remplacent leurs icônes ; sinon, jusqu'à celui où plus rien n'est groupé.
        private func zoomIn(on members: [MarkerItem]) {
            guard let box = BoundingBox(around: members.map(\.coordinate)) else { return }
            let rect = MKMapRect(box)
            let limit = members.contains { $0.sort == .hike } ? MapHike.tracesMinZoom : MarkerLayout.groupingMaxZoom
            let wanted = max(scaleFitting(rect), map.scale(forZoom: limit))
            set(center: MKMapPoint(x: rect.midX, y: rect.midY), scale: min(map.mapPointsPerPoint / 2, wanted))
        }

        // MARK: Position

        private func center(on location: CLLocation) {
            // Zoom gardé s'il est déjà plus fort ; moins fort si la position est très imprécise.
            let point = MKMapPoint(location.coordinate)
            let width = 2 * max(location.horizontalAccuracy, 1) * MKMapPointsPerMeterAtLatitude(location.coordinate.latitude)
            let precise = max(map.scale(forZoom: 15), width / min(clearFrame.width, clearFrame.height))
            set(center: point, scale: min(map.mapPointsPerPoint, precise))
        }

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            guard isAwaitingUser, let location = userLocation.location else { return }
            isAwaitingUser = false
            center(on: location)
        }

        func mapView(_ mapView: MKMapView, didFailToLocateUserWithError error: any Error) {
            guard isAwaitingUser else { return }
            isAwaitingUser = false
            model.locationUnavailable()
        }
    }
}

nonisolated private final class StageHighlight: MKMultiPolyline {}
nonisolated private final class WayBack: MKPolyline {}

/// Aspect d'un segment selon son état.
nonisolated private enum LineStyle: CaseIterable {
    case solid, jump, pending, notFound

    init(_ segment: Hike.Segment) {
        self = switch segment.status {
        case .notFound: .notFound
        case .pending: .pending
        case .computed: segment.isJump ? .jump : .solid
        }
    }
}

nonisolated private final class SelectedTrace: MKMultiPolyline {
    var style = LineStyle.solid
}

private extension MKMapRect {
    init(_ box: BoundingBox) {
        let topLeft = MKMapPoint(CLLocationCoordinate2D(latitude: box.north, longitude: box.west))
        let bottomRight = MKMapPoint(CLLocationCoordinate2D(latitude: box.south, longitude: box.east))
        self.init(x: topLeft.x, y: topLeft.y, width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
    }
}

/// Le zoom dépend de la taille de la vue, connue seulement à la première mise en page.
private final class ViewpointMapView: MKMapView {
    var pendingViewpoint: MapViewpoint?
    /// La vue de départ est en place : les mouvements comptent à partir de là.
    private(set) var isPlaced = false
    var onInsetsChange: () -> Void = {}
    /// MapKit place son lien d'après les marges de la vue : sans celles de l'écran, il descend tout en bas,
    /// assez loin du bord pour éviter l'arrondi de l'écran.
    var hasLowLegalLink = false {
        didSet {
            guard hasLowLegalLink != oldValue else { return }
            insetsLayoutMarginsFromSafeArea = !hasLowLegalLink
            layoutMargins = hasLowLegalLink ? UIEdgeInsets(top: 8, left: 18, bottom: -3, right: 8) : .zero
        }
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        onInsetsChange()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let viewpoint = pendingViewpoint, bounds.width > 0, bounds.height > 0 else { return }
        pendingViewpoint = nil
        let scale = scale(forZoom: viewpoint.zoom)
        let size = MKMapSize(width: bounds.width * scale, height: bounds.height * scale)
        let center = MKMapPoint(viewpoint.center)
        setVisibleMapRect(MKMapRect(origin: MKMapPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), size: size), animated: false)
        // MapKit fait tenir la zone entre les marges de l'écran : sans cela, la carte reculerait à chaque lancement.
        let camera = camera.copy() as! MKMapCamera
        camera.centerCoordinateDistance *= scale / mapPointsPerPoint
        setCamera(camera, animated: false)
        setCenter(viewpoint.center, animated: false)
        isPlaced = true
        // La toute première zone doit charger son contenu, même si MapKit n'annonce aucun mouvement.
        delegate?.mapView?(self, regionDidChangeAnimated: false)
    }
}
