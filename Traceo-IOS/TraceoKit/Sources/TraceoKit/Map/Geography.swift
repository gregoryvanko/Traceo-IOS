import Foundation

public struct Coordinate: Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Distance en mètres, avec le même rayon terrestre que l'application web.
    public func distance(to other: Coordinate) -> Double {
        let rad = Double.pi / 180
        let dLat = (other.latitude - latitude) * rad, dLon = (other.longitude - longitude) * rad
        let a = pow(sin(dLat / 2), 2) + cos(latitude * rad) * cos(other.latitude * rad) * pow(sin(dLon / 2), 2)
        return 2 * 6_371_000 * asin(min(1, a.squareRoot()))
    }
}

/// Position au format de l'API : [longitude, latitude] ou [longitude, latitude, altitude].
extension Coordinate: Decodable {
    public init(from decoder: any Decoder) throws {
        var values = try decoder.unkeyedContainer()
        let longitude = try values.decode(Double.self)
        self.init(latitude: try values.decode(Double.self), longitude: longitude)
    }
}

public struct BoundingBox: Equatable, Sendable {
    public let west, south, east, north: Double

    /// Bornes ramenées à celles qu'accepte l'API.
    public init(west: Double, south: Double, east: Double, north: Double) {
        self.west = min(max(west, -180), 180)
        self.south = min(max(south, -90), 90)
        self.east = min(max(east, -180), 180)
        self.north = min(max(north, -90), 90)
    }

    public init?(around points: some Collection<Coordinate>) {
        guard let first = points.first else { return nil }
        var (west, east, south, north) = (first.longitude, first.longitude, first.latitude, first.latitude)
        for point in points.dropFirst() {
            west = min(west, point.longitude); east = max(east, point.longitude)
            south = min(south, point.latitude); north = max(north, point.latitude)
        }
        self.init(west: west, south: south, east: east, north: north)
    }

    /// « ouest,sud,est,nord », avec un point décimal quelle que soit la langue.
    var parameter: String {
        [west, south, east, north].map { String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), $0) }.joined(separator: ",")
    }
}
