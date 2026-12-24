import CoreGraphics
import Foundation

/// Géométrie des icônes de la carte, en points : fusion de celles qui se chevauchent et éventail.
/// Mêmes règles et mêmes résultats que `marker-layout.js` de l'application web.
public enum MarkerLayout {
    /// Espace minimal gardé entre deux icônes : plus proches, elles fusionnent.
    static let gap = 4.0
    /// Au-delà, toucher un groupe zoome sur lui au lieu d'ouvrir un éventail.
    public static let fanLimit = 10
    /// À partir de ce zoom, plus de regroupement.
    public static let groupingMaxZoom = 15.0

    public struct Box: Equatable, Sendable {
        public var center: CGPoint
        public var size: CGSize
        public init(center: CGPoint, size: CGSize) { self.center = center; self.size = size }

        public func overlaps(_ other: Box) -> Bool {
            abs(center.x - other.center.x) < (size.width + other.size.width) / 2 + MarkerLayout.gap
                && abs(center.y - other.center.y) < (size.height + other.size.height) / 2 + MarkerLayout.gap
        }
    }

    public struct Group: Sendable {
        public let box: Box
        /// Indices des points réunis.
        public let members: [Int]
    }

    /// Fusionne les points jusqu'à ce qu'aucune icône n'en touche une autre. `size` donne la taille de l'icône
    /// qui représente ces points : celle d'un groupe est plus large, une fusion peut donc en entraîner une autre.
    public static func merge(_ points: [CGPoint], size: ([Int]) -> CGSize) -> [Group] {
        func group(_ members: [Int]) -> Group {
            let count = Double(members.count)
            let center = CGPoint(x: members.reduce(0) { $0 + points[$1].x } / count, y: members.reduce(0) { $0 + points[$1].y } / count)
            return Group(box: Box(center: center, size: size(members)), members: members)
        }
        var placed: [Group] = []
        // Ordre fixe : le résultat ne dépend pas de l'ordre de chargement.
        for index in points.indices.sorted(by: { (points[$0].x, points[$0].y) < (points[$1].x, points[$1].y) }) {
            var current = group([index])
            while let hit = placed.firstIndex(where: { current.box.overlaps($0.box) }) {
                current = group(placed.remove(at: hit).members + current.members)
            }
            placed.append(current)
        }
        return placed
    }

    /// Décalages de `count` icônes écartées autour de leur groupe : en cercle jusqu'à 8, en spirale au-delà.
    public static func fanOffsets(count: Int, size: Double) -> [CGPoint] {
        let minRadius = 50.0, step = size + 10
        func point(_ radius: Double, _ angle: Double) -> CGPoint {
            CGPoint(x: radius * cos(angle - .pi / 2), y: radius * sin(angle - .pi / 2))
        }
        if count <= 8 {
            let radius = max(minRadius, count > 1 ? step / (2 * sin(.pi / Double(count))) : 0)
            return (0..<count).map { point(radius, 2 * .pi * Double($0) / Double(count)) }
        }
        var turned = 0.0
        return (0..<count).map { _ in
            let radius = minRadius + step * turned / (2 * .pi)
            defer { turned += step * 1.1 / radius }
            return point(radius, turned)
        }
    }

    /// Distance d'un point à une ligne brisée ; sert à savoir quelle trace est touchée.
    public static func distance(from point: CGPoint, to line: [CGPoint]) -> Double {
        guard var a = line.first else { return .infinity }
        var best = hypot(point.x - a.x, point.y - a.y)
        for b in line.dropFirst() {
            let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
            let t = length == 0 ? 0 : min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length))
            best = min(best, hypot(point.x - a.x - t * dx, point.y - a.y - t * dy))
            a = b
        }
        return best
    }
}
