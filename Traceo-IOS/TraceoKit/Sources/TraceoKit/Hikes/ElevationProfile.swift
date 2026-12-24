import Foundation

/// Chiffres d'une trace ou d'une étape, arrondis au mètre.
public struct TrackStats: Equatable, Sendable {
    public var distance = 0
    public var ascent = 0
    public var descent = 0
    /// `nil` : aucune altitude connue.
    public var minElevation: Int?
    public var maxElevation: Int?
}

/// Profil altimétrique : port de public/js/track-stats.js, pour donner les mêmes chiffres que le web.
public struct ElevationProfile: Sendable {
    public struct Point: Equatable, Sendable {
        public let coordinate: Coordinate
        /// Mètres depuis le départ, sauts non comptés.
        public let distance: Double
        /// Connue ou interpolée ; `nil` seulement si la trace n'a aucune altitude.
        public fileprivate(set) var elevation: Double?
        /// Point d'arrivée d'un saut : une nouvelle portion commence.
        let isAfterJump: Bool
    }

    public private(set) var points: [Point] = []
    public private(set) var hasElevation = false
    /// Points du profil couverts par chaque segment.
    let segmentRanges: [ClosedRange<Int>]

    /// A-31 : une variation compte à partir de 5 m depuis le dernier point retenu.
    static let threshold = 5.0

    public init(_ segments: [Hike.Segment]) {
        var points: [Point] = [], ranges: [ClosedRange<Int>] = []
        var distance = 0.0
        for segment in segments {
            let isJoined = points.last.map { $0.coordinate == segment.points.first?.coordinate } ?? false
            let from = isJoined ? points.count - 1 : points.count
            for point in segment.points {
                if let last = points.last, last.coordinate == point.coordinate {
                    if last.elevation == nil { points[points.count - 1].elevation = point.elevation }
                    continue
                }
                let isJump = segment.isJump && !points.isEmpty
                if let last = points.last, !isJump { distance += Self.meters(last.coordinate, point.coordinate) }
                points.append(Point(coordinate: point.coordinate, distance: distance, elevation: point.elevation, isAfterJump: isJump))
            }
            let to = max(0, points.count - 1)
            ranges.append(min(from, to)...to)
        }
        self.points = points
        segmentRanges = ranges
        hasElevation = fillElevations()
    }

    /// Haversine, avec le rayon de track-stats.js.
    private static func meters(_ a: Coordinate, _ b: Coordinate) -> Double {
        let rad = Double.pi / 180
        let dLat = (b.latitude - a.latitude) * rad, dLon = (b.longitude - a.longitude) * rad
        let h = pow(sin(dLat / 2), 2) + cos(a.latitude * rad) * cos(b.latitude * rad) * pow(sin(dLon / 2), 2)
        return 2 * 6_371_008.8 * asin(min(1, h.squareRoot()))
    }

    /// A-35 : altitudes manquantes interpolées selon la distance, prolongées aux extrémités.
    private mutating func fillElevations() -> Bool {
        let known = points.indices.filter { points[$0].elevation != nil }
        guard let first = known.first, let last = known.last else { return false }
        for i in 0..<first { points[i].elevation = points[first].elevation }
        for i in (last + 1)..<max(points.count, last + 1) { points[i].elevation = points[last].elevation }
        for (from, to) in zip(known, known.dropFirst()) where to > from + 1 {
            let a = points[from], b = points[to]
            guard let low = a.elevation, let high = b.elevation else { continue }
            let span = b.distance - a.distance
            for i in (from + 1)..<to { points[i].elevation = low + (high - low) * (span > 0 ? (points[i].distance - a.distance) / span : 0) }
        }
        return true
    }

    /// Chiffres d'une portion, par défaut toute la trace.
    public func stats(_ range: ClosedRange<Int>? = nil) -> TrackStats {
        guard !points.isEmpty else { return TrackStats() }
        let part = points[range ?? 0...(points.count - 1)]
        var stats = TrackStats(distance: Self.rounded(part.last!.distance - part.first!.distance))
        guard hasElevation else { return stats }
        var ascent = 0.0, descent = 0.0, low = Double.infinity, high = -Double.infinity
        var reference: Double?
        for (index, point) in zip(part.indices, part) {
            guard let elevation = point.elevation else { continue }
            low = min(low, elevation); high = max(high, elevation)
            // La différence d'altitude d'un saut ne compte pas.
            if point.isAfterJump, index > part.startIndex { reference = nil }
            guard let from = reference else { reference = elevation; continue }
            if elevation - from >= Self.threshold { ascent += elevation - from; reference = elevation }
            else if from - elevation >= Self.threshold { descent += from - elevation; reference = elevation }
        }
        stats.ascent = Self.rounded(ascent)
        stats.descent = Self.rounded(descent)
        stats.minElevation = Self.rounded(low)
        stats.maxElevation = Self.rounded(high)
        return stats
    }

    /// Arrondi de JavaScript : -7,5 donne -7.
    private static func rounded(_ value: Double) -> Int { Int((value + 0.5).rounded(.down)) }

    /// Indices d'au plus `limit` points environ, premier et dernier compris : assez pour le dessin.
    public func sampled(limit: Int = 1500) -> [Int] {
        guard points.count > limit else { return Array(points.indices) }
        let step = (points.count + limit - 1) / limit
        var result = Array(stride(from: 0, to: points.count, by: step))
        if result.last != points.count - 1 { result.append(points.count - 1) }
        return result
    }

    /// Point du profil le plus proche d'une distance depuis le départ.
    public func index(atDistance distance: Double) -> Int? {
        guard !points.isEmpty else { return nil }
        var low = 0, high = points.count - 1
        while low < high {
            let middle = (low + high) / 2
            if points[middle].distance < distance { low = middle + 1 } else { high = middle }
        }
        return low > 0 && distance - points[low - 1].distance < points[low].distance - distance ? low - 1 : low
    }

    /// Lignes continues d'une portion, coupées aux sauts.
    public func lines(in range: ClosedRange<Int>) -> [[Coordinate]] {
        var lines: [[Coordinate]] = [[]]
        for index in range {
            if points[index].isAfterJump, index > range.lowerBound { lines.append([]) }
            lines[lines.count - 1].append(points[index].coordinate)
        }
        return lines.filter { $0.count > 1 }
    }
}

/// Étape d'une randonnée : port de public/js/stages.js.
public struct Stage: Identifiable, Equatable, Sendable {
    /// À partir de 0.
    public let index: Int
    /// Comment elle finit ; `nil` : l'arrivée.
    public let stop: Hike.Waypoint.Stop?
    public let bivouac: Place?
    /// Vide : « Étape n ».
    public let name: String
    public let note: String
    /// Portion du profil.
    public let range: ClosedRange<Int>
    public let stats: TrackStats
    public var id: Int { index }

    static func list(of hike: Hike, profile: ElevationProfile) -> [Stage] {
        let waypoints = hike.waypoints
        guard waypoints.count > 1, !profile.points.isEmpty else { return [] }
        let last = waypoints.count - 1
        // Seuls les arrêts du milieu coupent la randonnée.
        let ends = (1..<last).filter { waypoints[$0].stop != nil } + [last]
        var start = 0
        return ends.enumerated().map { index, end in
            let point = waypoints[end]
            let isPlainEnd = end == last && point.stop == nil
            let ranges = profile.segmentRanges
            let from = start < ranges.count ? ranges[start].lowerBound : 0
            let to = end - 1 < ranges.count ? ranges[end - 1].upperBound : from
            start = end
            let range = min(from, to)...max(from, to)
            return Stage(
                index: index, stop: point.stop, bivouac: hike.bivouacs.first { $0.id == point.bivouacID },
                name: isPlainEnd ? hike.finalStage.name : point.stageName, note: isPlainEnd ? hike.finalStage.note : point.stageNote,
                range: range, stats: profile.stats(range)
            )
        }
    }
}
