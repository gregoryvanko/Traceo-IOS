import MapKit
import TraceoKit

/// Icône posée sur la carte : un élément, ou plusieurs trop proches pour être séparés.
final class MarkerAnnotation: NSObject, MKAnnotation {
    // Observée par MapKit : la changer dans une animation fait glisser l'icône.
    @objc dynamic var coordinate: CLLocationCoordinate2D
    let members: [MarkerItem]
    let isFanned: Bool
    let isSelected: Bool
    var title: String? { members.count == 1 ? members[0].title : String(localized: "\(members.count) éléments proches") }

    init(_ members: [MarkerItem], at coordinate: CLLocationCoordinate2D, isFanned: Bool = false, isSelected: Bool = false) {
        self.members = members
        self.coordinate = coordinate
        self.isFanned = isFanned
        self.isSelected = isSelected
    }
}

/// Départ ou arrivée d'une trace, ou lieu trouvé : ne se touche pas.
final class DotAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let image: UIImage
    let isAbove: Bool
    init(_ image: UIImage, at coordinate: CLLocationCoordinate2D, isAbove: Bool = false) {
        self.image = image
        self.coordinate = coordinate
        self.isAbove = isAbove
    }
}

/// Endroit touché sur le profil : suit le doigt.
final class MovingDot: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    init(at coordinate: CLLocationCoordinate2D) { self.coordinate = coordinate }
}

nonisolated final class FanLeg: MKPolyline {}

/// Zone de toucher d'au moins 44 points, plus grande que le dessin.
final class MarkerView: MKAnnotationView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let margin = min(0, (bounds.width - 44) / 2, (bounds.height - 44) / 2)
        return bounds.insetBy(dx: margin, dy: margin).contains(point)
    }
}

/// Icônes de la carte : les randonnées (sous le zoom 12), bivouacs et POI trop proches fusionnent en une
/// pastille avec le nombre de chaque sorte ; la toucher les écarte en éventail.
final class MarkerLayer {
    private struct Fan {
        let group: MarkerAnnotation
        let markers: [MarkerAnnotation]
        let legs: [FanLeg]
        let hidden: [MarkerAnnotation]
    }

    private unowned let map: MKMapView
    private var items: [MarkerItem] = []
    private var selected: Place?
    private var shown: [String: MarkerAnnotation] = [:]
    private var scale = 0.0
    private var fan: Fan?

    init(map: MKMapView) { self.map = map }

    func show(_ items: [MarkerItem], selected: Place?) {
        guard items != self.items || selected != self.selected else { return }
        (self.items, self.selected) = (items, selected)
        layout()
    }

    /// Le regroupement ne dépend que du zoom, pas du déplacement.
    func zoomChanged() {
        if abs(map.mapPointsPerPoint / max(scale, .leastNonzeroMagnitude) - 1) > 0.001 { layout() }
    }

    /// L'éventail est placé en points d'écran : il ne survit pas à un changement de zoom.
    func zoomChanging() {
        if fan != nil, abs(map.mapPointsPerPoint / scale - 1) > 0.02 { closeFan(animated: false) }
    }

    private func layout() {
        guard map.bounds.width > 0 else { return }
        scale = map.mapPointsPerPoint
        let zoom = map.zoom(forScale: scale)
        let points = items.map { MKMapPoint($0.coordinate.location) }
        var wanted: [String: MarkerAnnotation] = [:]
        func add(_ members: [MarkerItem], at point: MKMapPoint, isSelected: Bool = false) {
            let annotation = MarkerAnnotation(members, at: point.coordinate, isSelected: isSelected)
            wanted[members.map(\.id).joined(separator: " ") + (isSelected ? " *" : "")] = annotation
        }
        if zoom >= MarkerLayout.groupingMaxZoom {
            for (item, point) in zip(items, points) { add([item], at: point) }
        } else {
            let screen = points.map { CGPoint(x: $0.x / scale, y: $0.y / scale) }
            for group in MarkerLayout.merge(screen, size: { MarkerArt.size(of: $0.map { items[$0] }) }) {
                add(group.members.map { items[$0] }, at: MKMapPoint(x: group.box.center.x * scale, y: group.box.center.y * scale))
            }
        }
        if let selected { add([.place(selected)], at: MKMapPoint(selected.coordinate.location), isSelected: true) }

        // Seules les icônes changées sont remplacées : le reste ne clignote pas.
        let kept = shown.filter { wanted[$0.key]?.members == $0.value.members }
        guard kept.count != shown.count || wanted.count != kept.count else { return }
        closeFan(animated: false)
        map.removeAnnotations(shown.filter { kept[$0.key] == nil }.map(\.value))
        let added = wanted.filter { kept[$0.key] == nil }
        shown = kept.merging(added) { $1 }
        map.addAnnotations(Array(added.values))
    }

    func isOpen(_ group: MarkerAnnotation) -> Bool { fan?.group === group }

    // MARK: Éventail

    func openFan(_ group: MarkerAnnotation) {
        closeFan(animated: false)
        let center = MKMapPoint(group.coordinate)
        func point(_ offset: CGPoint) -> MKMapPoint { MKMapPoint(x: center.x + offset.x * scale, y: center.y + offset.y * scale) }
        let offsets = MarkerLayout.fanOffsets(count: group.members.count, size: MarkerArt.side)
        let markers = group.members.map { MarkerAnnotation([$0], at: group.coordinate, isFanned: true) }
        let legs = offsets.map { offset in
            let ends = [center, point(offset)]
            return FanLeg(points: ends, count: ends.count)
        }
        // Les icônes voisines que l'éventail recouvrirait s'effacent tant qu'il est ouvert.
        let spots = offsets.map { MarkerLayout.Box(center: $0, size: CGSize(width: MarkerArt.side, height: MarkerArt.side)) }
        let hidden = shown.values.filter { other in
            guard other !== group else { return false }
            let at = MKMapPoint(other.coordinate)
            let box = MarkerLayout.Box(center: CGPoint(x: (at.x - center.x) / scale, y: (at.y - center.y) / scale), size: MarkerArt.size(of: other.members))
            return spots.contains { $0.overlaps(box) }
        }
        let opened = Fan(group: group, markers: markers, legs: legs, hidden: hidden)
        fan = opened
        map.addOverlays(legs, level: .aboveLabels)
        map.addAnnotations(markers)
        refreshOpacity()
        // Les vues n'existent qu'au tour suivant.
        Task { [weak self] in
            guard let self, fan?.group === group else { return }
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.2, delay: 0, options: .curveEaseOut) {
                for (marker, offset) in zip(markers, offsets) { marker.coordinate = point(offset).coordinate }
            }
        }
    }

    func closeFan(animated: Bool) {
        guard let closed = fan else { return }
        fan = nil
        map.removeOverlays(closed.legs)
        let finish = { [map] in
            map.removeAnnotations(closed.markers)
            self.refreshOpacity()
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled else { return finish() }
        UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseOut) {
            for marker in closed.markers { marker.coordinate = closed.group.coordinate }
        } completion: { _ in finish() }
    }

    /// À appliquer aussi aux vues que MapKit recrée quand elles reviennent à l'écran.
    func style(_ view: MKAnnotationView, for annotation: MarkerAnnotation) {
        let isHidden = fan?.hidden.contains { $0 === annotation } ?? false
        view.alpha = isHidden ? 0 : fan?.group === annotation ? 0.3 : 1
        view.isEnabled = !isHidden
    }

    private func refreshOpacity() {
        for annotation in shown.values { if let view = map.view(for: annotation) { style(view, for: annotation) } }
    }
}

extension Coordinate {
    var location: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

extension MKMapView {
    /// Échelle : unités de MapKit par point d'écran.
    var mapPointsPerPoint: Double { visibleMapRect.width / max(bounds.width, 1) }

    /// Zoom au sens des cartes en tuiles de 256 points.
    func zoom(forScale scale: Double) -> Double { log2(MKMapSize.world.width / (256 * scale)) }
    func scale(forZoom zoom: Double) -> Double { MKMapSize.world.width / (256 * pow(2, zoom)) }
}
