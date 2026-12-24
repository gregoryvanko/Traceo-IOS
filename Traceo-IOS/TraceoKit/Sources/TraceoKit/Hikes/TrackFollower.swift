import Foundation

/// Position mesurée par l'appareil. Elle n'est ni envoyée ni enregistrée (C-10).
public struct Position: Equatable, Sendable {
    public let coordinate: Coordinate
    /// En mètres.
    public let accuracy: Double
    public init(_ coordinate: Coordinate, accuracy: Double) { (self.coordinate, self.accuracy) = (coordinate, max(accuracy, 0)) }
}

/// Endroit où la trace s'approche le plus de la position.
public struct Passage: Equatable, Sendable {
    public let coordinate: Coordinate
    /// Mètres depuis le départ.
    public let distance: Double
    /// Mètres jusqu'à la position.
    public let offset: Double
    public let elevation: Double?
}

/// Suit une personne le long de la trace (C-13) : port de public/js/track-position.js.
///
/// Une trace qui revient sur ses pas passe plusieurs fois au même endroit : on compare la nouvelle position à la
/// dernière mesurée pour connaître le sens de marche, et on retient le passage parcouru dans ce sens.
public struct TrackFollower: Sendable {
    public struct Place: Equatable, Sendable {
        public let passage: Passage
        /// À plus de 20 m de la trace, augmentés de la précision du GPS.
        public let isFar: Bool
        /// Longueur de la trace.
        public let total: Double
        public var left: Double { max(0, total - passage.distance) }
        /// 100 seulement quand il ne reste rien.
        public var percent: Int { passage.distance >= total ? 100 : min(99, Int((passage.distance / total * 100).rounded())) }
    }

    /// Le GPS bouge même à l'arrêt : le sens ne se lit qu'après ce déplacement.
    static let startMeters = 30.0
    /// Sens connu : revenir un peu en arrière ne fait pas sauter à l'autre bout de la randonnée.
    static let turnMeters = 100.0
    static func farLimit(_ position: Position) -> Double { 20 + position.accuracy }
    /// Écart sous lequel deux passages sont jugés équivalents : la précision du GPS, bornée.
    private static let tolerance = 10.0...30.0
    /// À distance presque égale, le passage de devant l'emporte : au bout d'un aller-retour, on repart vers l'arrivée.
    private static let forwardBonus = 60.0
    private static let metersPerDegree = 111_195.0

    /// Dernière place connue, en mètres depuis le départ.
    public private(set) var distance: Double?
    /// Position de comparaison, pour lire le sens.
    private var reference: (position: Position, passages: [Passage])?
    private var isDirectionKnown = false

    public init(distance: Double? = nil) { self.distance = distance }

    /// `nil` : trace vide.
    public mutating func move(along points: [ElevationProfile.Point], to position: Position) -> Place? {
        let passages = Self.passages(points, position)
        guard var place = closest(passages), let total = points.last?.distance else { return nil }
        let limit = Self.farLimit(position)
        // Loin de la trace, la place n'est pas retenue, et le sens sera relu au retour.
        if place.offset > limit {
            reference = nil
            return Place(passage: place, isFar: true, total: total)
        }
        if let reference {
            /// Avancée depuis la position de comparaison : positive dans le sens de la trace.
            func progress(_ passage: Passage) -> Double {
                reference.passages.map { passage.distance - $0.distance }.min { abs($0) < abs($1) } ?? 0
            }
            let moved = Self.meters(reference.position.coordinate, position.coordinate)
            let isForward = progress(place) > 0
            if moved >= max(isDirectionKnown ? Self.turnMeters : Self.startMeters, 2 * position.accuracy) {
                if !isForward, let ahead = closest(passages.filter { $0.offset <= limit && progress($0) > 0 }) { place = ahead }
                isDirectionKnown = true
                self.reference = (position, passages)
            } else if isDirectionKnown, isForward {
                self.reference = (position, passages) // le recul se compte depuis le plus loin
            }
        } else {
            reference = (position, passages)
        }
        distance = place.distance
        return Place(passage: place, isFar: false, total: total)
    }

    /// Passage le plus proche de la dernière place connue ; à défaut, le premier.
    private func closest(_ passages: [Passage]) -> Passage? {
        func cost(_ passage: Passage) -> Double {
            guard let distance else { return passage.distance }
            return passage.distance >= distance ? max(0, passage.distance - distance - Self.forwardBonus) : distance - passage.distance
        }
        return passages.min { (cost($0), $0.offset) < (cost($1), $1.offset) }
    }

    private static func delta(_ degrees: Double) -> Double { degrees > 180 ? degrees - 360 : degrees < -180 ? degrees + 360 : degrees }
    private static func scale(_ latitude: Double) -> Double { cos(latitude * .pi / 180) * metersPerDegree }
    private static func meters(_ a: Coordinate, _ b: Coordinate) -> Double {
        hypot(delta(b.longitude - a.longitude) * scale(a.latitude), (b.latitude - a.latitude) * metersPerDegree)
    }

    /// Tous les endroits où la trace passe au plus près, dans son ordre.
    static func passages(_ points: [ElevationProfile.Point], _ position: Position) -> [Passage] {
        guard points.count > 1 else { return [] }
        // Plan local centré sur la position, en mètres.
        let at = position.coordinate, scale = scale(at.latitude)
        func plane(_ point: ElevationProfile.Point) -> (x: Double, y: Double) {
            (delta(point.coordinate.longitude - at.longitude) * scale, (point.coordinate.latitude - at.latitude) * metersPerDegree)
        }
        // Point le plus proche sur chaque portion entre deux points de la trace.
        var offsets = [Double](repeating: .infinity, count: points.count - 1), ratios = [Double](repeating: 0, count: points.count - 1)
        var a = plane(points[0])
        for i in offsets.indices {
            let b = plane(points[i + 1])
            if !points[i + 1].isAfterJump { // on ne marche pas dans un transport
                let (dx, dy) = (b.x - a.x, b.y - a.y), length = dx * dx + dy * dy
                let ratio = length > 0 ? min(1, max(0, -(a.x * dx + a.y * dy) / length)) : 0
                ratios[i] = ratio
                offsets[i] = hypot(a.x + ratio * dx, a.y + ratio * dy)
            }
            a = b
        }
        guard let nearest = offsets.min(), nearest.isFinite else { return [] }
        let limit = nearest + min(tolerance.upperBound, max(tolerance.lowerBound, position.accuracy))
        return offsets.indices.compactMap { i in
            guard offsets[i] <= limit else { return nil }
            // Bout de portion : la voisine s'approche davantage, c'est elle qui compte.
            if ratios[i] == 0, i > 0, offsets[i - 1] < offsets[i] { return nil }
            if ratios[i] == 1, i + 1 < offsets.count, offsets[i + 1] < offsets[i] { return nil }
            let (from, to) = (points[i], points[i + 1])
            func between(_ low: Double, _ high: Double) -> Double { low + (high - low) * ratios[i] }
            return Passage(
                coordinate: Coordinate(latitude: between(from.coordinate.latitude, to.coordinate.latitude), longitude: between(from.coordinate.longitude, to.coordinate.longitude)),
                distance: between(from.distance, to.distance), offset: offsets[i],
                elevation: from.elevation.flatMap { low in to.elevation.map { between(low, $0) } }
            )
        }
    }
}
