import CoreGraphics
import Foundation

/// Adresse d'une tuile de carte (projection Web Mercator, y vers le sud).
public struct TileID: Hashable, Sendable {
    public let z, x, y: Int

    public init(z: Int, x: Int, y: Int) {
        self.z = z
        self.x = x
        self.y = y
    }

    /// Adresse chez la source, d'après son modèle {z}/{x}/{y}.
    func url(_ template: String) -> URL? {
        URL(string: template.replacing("{z}", with: "\(z)").replacing("{x}", with: "\(x)").replacing("{y}", with: "\(y)"))
    }

    /// La tuile de zoom `zoom` (plus faible ou égal) qui contient celle-ci.
    public func ancestor(at zoom: Int) -> TileID {
        guard zoom < z else { return self }
        return TileID(z: zoom, x: x >> (z - zoom), y: y >> (z - zoom))
    }

    /// La tuile qui contient un lieu.
    public static func containing(latitude: Double, longitude: Double, zoom: Int) -> TileID {
        let n = Double(1 << zoom)
        let lat = latitude * .pi / 180
        let x = (longitude + 180) / 360 * n
        let y = (1 - asinh(tan(lat)) / .pi) / 2 * n
        let last = (1 << zoom) - 1
        return TileID(z: zoom, x: min(max(Int(x), 0), last), y: min(max(Int(y), 0), last))
    }
}
