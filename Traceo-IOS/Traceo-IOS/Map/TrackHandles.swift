import MapKit
import TraceoKit

/// Poignée d'un point de passage, en mode édition.
final class HandleAnnotation: NSObject, MKAnnotation {
    enum Style: Hashable { case start, plain, finish, loop, end, bivouac, locked }

    @objc dynamic var coordinate: CLLocationCoordinate2D
    fileprivate(set) var style: Style
    fileprivate(set) var isChosen = false

    init(at coordinate: CLLocationCoordinate2D, style: Style) {
        self.coordinate = coordinate
        self.style = style
    }

    var image: UIImage { MarkerArt.handle(style, isChosen: isChosen) }
}

/// Édition de la trace au doigt (A-11, A-15, A-16, A-23) : poignées à glisser, points à insérer en tirant sur
/// la trace après un appui long, menus ouverts d'un toucher.
final class TrackHandles: NSObject, UIGestureRecognizerDelegate {
    private static let handleReach = 24.0, traceReach = 16.0

    private unowned let map: MKMapView
    private let model: MapModel
    private var handles: [HandleAnnotation] = []
    private let guide = CAShapeLayer()
    private let reticle = UIImageView(image: MarkerArt.reticle)
    private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(dragHandle))
    private lazy var press = UILongPressGestureRecognizer(target: self, action: #selector(pullTrace))

    private struct Drag {
        let handle: HandleAnnotation
        /// Points voisins, reliés à la poignée par une ligne droite pendant le geste.
        let neighbors: [CLLocationCoordinate2D]
        /// Écart entre le doigt et le centre de la poignée, pour qu'elle ne saute pas.
        let offset: CGPoint
        let finish: (Coordinate) -> Void
    }
    private var drag: Drag?
    private var revealed: (point: Coordinate?, clear: CGRect) = (nil, .zero)
    /// Où le doigt s'est posé : iOS n'annonce un glisser qu'après une dizaine de points.
    private var start = CGPoint.zero

    init(map: MKMapView, model: MapModel) {
        self.map = map
        self.model = model
        super.init()
        guide.fillColor = nil
        guide.strokeColor = UIColor.traceoBlue.cgColor
        guide.lineWidth = 3
        guide.lineDashPattern = [6, 6]
        map.layer.addSublayer(guide)
        reticle.isHidden = true
        map.addSubview(reticle)
        pan.maximumNumberOfTouches = 1
        press.minimumPressDuration = 0.35
        for gesture in [pan, press] {
            gesture.delegate = self
            gesture.isEnabled = false
            map.addGestureRecognizer(gesture)
        }
    }

    private var focus: HikeFocus? { model.focus.flatMap { $0.isEditing ? $0 : nil } }
    private var track: Track? { focus?.editor?.track }

    // MARK: Affichage

    func update(clear: CGRect) {
        let isEditing = focus != nil, center = CGPoint(x: clear.midX, y: clear.midY)
        if pan.isEnabled != isEditing {
            pan.isEnabled = isEditing
            press.isEnabled = isEditing
            // Un double toucher poserait un point et zoomerait à la fois ; le pincement, lui, reste.
            for gesture in Self.doubleTaps(in: map) { gesture.isEnabled = !isEditing }
        }
        placeReticle(at: center)
        if drag != nil, isEditing { return } // la poignée suit le doigt
        defer { reveal(in: clear) }
        let points = track?.waypoints ?? []
        let chosen: Int? = if case .point(let index) = focus?.target { index } else { nil }
        if handles.count > points.count {
            map.removeAnnotations(Array(handles[points.count...]))
            handles.removeLast(handles.count - points.count)
        }
        var added: [HandleAnnotation] = []
        for (index, point) in points.enumerated() {
            let style = style(of: index)
            guard index < handles.count else {
                let handle = HandleAnnotation(at: point.coordinate.location, style: style)
                handles.append(handle)
                added.append(handle)
                continue
            }
            let handle = handles[index], location = point.coordinate.location
            if handle.coordinate.latitude != location.latitude || handle.coordinate.longitude != location.longitude { handle.coordinate = location }
            guard handle.style != style || handle.isChosen != (index == chosen) else { continue }
            (handle.style, handle.isChosen) = (style, index == chosen)
            if let view = map.view(for: handle) { self.style(view, for: handle) }
        }
        if !added.isEmpty { map.addAnnotations(added) }
    }

    /// Un menu ou une fiche ne doit pas cacher son point : la carte glisse juste assez.
    private func reveal(in clear: CGRect) {
        let point: Coordinate? = switch focus?.target {
        case .point(let index): focus?.editor?.track.waypoints[index].coordinate
        case .segment(_, let at): at
        case nil: model.placing == nil ? model.placeFocus?.place.coordinate : nil
        }
        guard point != revealed.point || clear != revealed.clear else { return }
        revealed = (point, clear)
        guard let point else { return }
        let at = map.convert(point.location, toPointTo: map), area = clear.insetBy(dx: 0, dy: 24)
        guard area.height > 0, at.y > area.maxY else { return }
        let center = map.convert(map.centerCoordinate, toPointTo: map)
        map.setCenter(map.convert(CGPoint(x: center.x, y: center.y + at.y - area.maxY), toCoordinateFrom: map), animated: true)
    }

    private static func doubleTaps(in view: UIView) -> [UIGestureRecognizer] {
        (view.gestureRecognizers ?? []).filter { ($0 as? UITapGestureRecognizer).map { $0.numberOfTapsRequired == 2 && $0.numberOfTouchesRequired == 1 } ?? false }
            + view.subviews.flatMap(doubleTaps)
    }

    func placeReticle(at center: CGPoint) {
        reticle.isHidden = focus?.showsReticle != true && model.placing == nil
        reticle.center = center
        if !reticle.isHidden { map.bringSubviewToFront(reticle) }
    }

    /// Endroit visé par le réticule ou la croix.
    var aim: Coordinate? { reticle.isHidden ? nil : coordinate(at: reticle.center) }

    func style(_ view: MKAnnotationView, for handle: HandleAnnotation) {
        view.image = handle.image
        view.zPriority = handle.isChosen ? .max : MKAnnotationViewZPriority(rawValue: 900)
    }

    private func style(of index: Int) -> HandleAnnotation.Style {
        guard let editor = focus?.editor else { return .plain }
        let points = editor.track.waypoints
        switch points[index].stop {
        case .bivouac: return editor.canMove(index) ? .bivouac : .locked
        case .end: return .end
        case nil:
            // Boucle fermée : l'arrivée recouvre exactement le départ.
            if points.count > 1, !editor.track.canLoop, index == points.count - 1 { return .loop }
            return index == 0 ? .start : index == points.count - 1 ? .finish : .plain
        }
    }

    // MARK: Toucher

    /// En mode édition, un toucher ouvre un menu ou ajoute un point (A-11, A-23).
    func tapped(at location: CGPoint) {
        guard let focus, let track else { return }
        // Un toucher qui ferme un menu n'ajoute rien.
        let hadMenu = focus.target != nil
        if let index = handle(at: location) {
            focus.target = focus.target == .point(index) ? nil : .point(index)
        } else if let (index, point) = segment(at: location, in: track) {
            focus.target = .segment(index, at: point)
        } else if hadMenu {
            focus.target = nil
        } else {
            let mode = model.segmentMode
            focus.edit { $0.adding(self.coordinate(at: location), mode: mode) }
        }
    }

    func isHandle(at location: CGPoint) -> Bool { handle(at: location) != nil }

    /// Poignée sous le doigt ; la dernière est au-dessus des autres.
    private func handle(at location: CGPoint) -> Int? {
        guard let track else { return nil }
        let away = track.waypoints.map { point in
            let at = map.convert(point.coordinate.location, toPointTo: map)
            return hypot(at.x - location.x, at.y - location.y)
        }
        guard let index = away.indices.reversed().min(by: { away[$0] < away[$1] }), away[index] <= Self.handleReach else { return nil }
        return index
    }

    /// Segment sous le doigt, et l'endroit de la trace le plus proche.
    private func segment(at location: CGPoint, in track: Track) -> (index: Int, point: Coordinate)? {
        let scale = map.mapPointsPerPoint, touched = MKMapPoint(map.convert(location, toCoordinateFrom: map))
        var best: (index: Int, point: CGPoint, away: Double)?
        for (index, segment) in track.segments.enumerated() {
            var last: CGPoint?
            for point in segment.points {
                // Repère centré sur le doigt, en points d'écran.
                let at = MKMapPoint(point.coordinate.location)
                let here = CGPoint(x: (at.x - touched.x) / scale, y: (at.y - touched.y) / scale)
                defer { last = here }
                guard let from = last else { continue }
                let near = Self.nearest(to: .zero, from, here)
                let away = hypot(near.x, near.y)
                if away <= Self.traceReach, away < best?.away ?? .infinity { best = (index, near, away) }
            }
        }
        return best.map { best in
            let at = MKMapPoint(x: touched.x + best.point.x * scale, y: touched.y + best.point.y * scale).coordinate
            return (best.index, Coordinate(latitude: at.latitude, longitude: at.longitude).rounded)
        }
    }

    private static func nearest(to point: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
        let t = length == 0 ? 0 : min(max(((point.x - a.x) * dx + (point.y - a.y) * dy) / length, 0), 1)
        return CGPoint(x: a.x + t * dx, y: a.y + t * dy)
    }

    private func coordinate(at point: CGPoint) -> Coordinate {
        let at = map.convert(point, toCoordinateFrom: map)
        return Coordinate(latitude: at.latitude, longitude: at.longitude).rounded
    }

    // MARK: Glisser

    /// A-15 : déplacer un point.
    @objc private func dragHandle(_ gesture: UIPanGestureRecognizer) {
        let location = gesture.location(in: map)
        if gesture.state == .began, let focus, let track {
            guard let index = handle(at: start), handles.indices.contains(index) else { return }
            let center = map.convert(handles[index].coordinate, toPointTo: map)
            focus.target = nil
            drag = Drag(
                handle: handles[index],
                neighbors: [index - 1, index + 1].filter(track.waypoints.indices.contains).map { track.waypoints[$0].coordinate.location },
                offset: CGPoint(x: center.x - start.x, y: center.y - start.y)
            ) { point in focus.edit { $0.moving(index, to: point) } }
        }
        follow(gesture, at: location)
    }

    /// A-16 : un appui long sur la trace y prend un nouveau point, à poser où l'on veut.
    @objc private func pullTrace(_ gesture: UILongPressGestureRecognizer) {
        let location = gesture.location(in: map)
        if gesture.state == .began, let focus, let track, let (index, _) = segment(at: location, in: track) {
            UIImpactFeedbackGenerator(style: .medium, view: map).impactOccurred()
            focus.target = nil
            map.isScrollEnabled = false
            let handle = HandleAnnotation(at: map.convert(location, toCoordinateFrom: map), style: .plain)
            map.addAnnotation(handle)
            drag = Drag(handle: handle, neighbors: [track.waypoints[index], track.waypoints[index + 1]].map(\.coordinate.location), offset: .zero) { [map] point in
                focus.edit { $0.inserting(point, inSegment: index) }
                map.removeAnnotation(handle)
            }
        }
        follow(gesture, at: location)
    }

    private func follow(_ gesture: UIGestureRecognizer, at location: CGPoint) {
        guard let drag else { return }
        let point = CGPoint(x: location.x + drag.offset.x, y: location.y + drag.offset.y)
        switch gesture.state {
        case .began, .changed:
            drag.handle.coordinate = map.convert(point, toCoordinateFrom: map)
            let path = UIBezierPath()
            for neighbor in drag.neighbors {
                path.move(to: map.convert(neighbor, toPointTo: map))
                path.addLine(to: point)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            guide.path = path.cgPath
            CATransaction.commit()
        default:
            self.drag = nil
            guide.path = nil
            map.isScrollEnabled = true
            if gesture.state == .ended {
                drag.finish(coordinate(at: point))
            } else {
                // Geste interrompu (appel, second doigt) : rien ne change.
                if !handles.contains(where: { $0 === drag.handle }) { map.removeAnnotation(drag.handle) }
            }
            update(clear: revealed.clear)
        }
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gesture === pan { start = touch.location(in: map) }
        return true
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let focus, let track, drag == nil else { return false }
        let location = gesture.location(in: map)
        if gesture === pan {
            // Un bivouac verrouillé ne se déplace pas : le geste déplace la carte.
            return handle(at: start).map { focus.editor?.canMove($0) == true } ?? false
        }
        return handle(at: location) == nil && segment(at: location, in: track) != nil
    }

    /// La carte attend de savoir si le doigt tient une poignée.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gesture === pan && other is UIPanGestureRecognizer
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { gesture === press }
}
