import Foundation
import Testing
@testable import TraceoKit

/// Mêmes cas que test/follow.test.js.
struct FollowTests {
    private static let latitude = 50.0
    private static let north = 1 / 111_195.0
    private static let east = north / cos(latitude * .pi / 180)

    private func coordinate(_ east: Double, _ north: Double) -> Coordinate {
        Coordinate(latitude: Self.latitude + north * Self.north, longitude: 5 + east * Self.east)
    }
    private func at(_ east: Double, _ north: Double, _ accuracy: Double = 5) -> Position { Position(coordinate(east, north), accuracy: accuracy) }
    private func track(_ points: [(Double, Double)], _ mode: Hike.Segment.Mode = .routed, elevations: [Double?]? = nil) -> Hike.Segment {
        Hike.Segment(mode, .computed, points.enumerated().map { TrackPoint(coordinate($1.0, $1.1), elevation: elevations == nil ? 100 : elevations![$0]) })
    }
    private func profile(_ segments: Hike.Segment...) -> [ElevationProfile.Point] { ElevationProfile(segments).points }
    private func place(_ points: [ElevationProfile.Point], _ position: Position, last: Double? = nil) -> TrackFollower.Place? {
        var follower = TrackFollower(distance: last)
        return follower.move(along: points, to: position)
    }
    private func expect(_ value: Double?, near wanted: Double, _ margin: Double = 3, _ location: SourceLocation = #_sourceLocation) {
        #expect(value.map { abs($0 - wanted) <= margin } ?? false, "\(value ?? .nan) au lieu de \(wanted)", sourceLocation: location)
    }
    private var thereAndBack: [ElevationProfile.Point] { profile(track([(0, 0), (500, 0), (1000, 0), (500, 0), (0, 0)])) }

    @Test func `entre deux points, avec son altitude`() {
        let found = place(profile(track([(0, 0), (1000, 0)], elevations: [100, 300])), at(250, 15))
        #expect(found?.isFar == false)
        expect(found?.passage.distance, near: 250); expect(found?.passage.elevation, near: 150)
        expect(found?.passage.offset, near: 15); expect(found?.total, near: 1000); expect(found?.left, near: 750)
    }

    @Test func `loin de la trace au-delà de 20 m plus la précision`() {
        let points = profile(track([(0, 0), (1000, 0)]))
        #expect(place(points, at(500, 29, 10))?.isFar == false && place(points, at(500, 31, 16))?.isFar == false)
        let far = place(points, at(500, 31, 10))
        #expect(far?.isFar == true && place(points, at(300, 5000))?.isFar == true)
        expect(far?.passage.distance, near: 500)
        expect(far.map { ($0.passage.coordinate.latitude - Self.latitude) / Self.north }, near: 0, 0.1)
    }

    @Test func `part parcourue : 100 seulement à l'arrivée`() {
        func percent(_ done: Double, _ total: Double) -> Int {
            TrackFollower.Place(passage: Passage(coordinate: coordinate(0, 0), distance: done, offset: 0, elevation: nil), isFar: false, total: total).percent
        }
        let found: [Int] = [percent(0, 57), percent(8, 57), percent(999, 1000), percent(57, 57), percent(0, 0)]
        #expect(found == [0, 14, 99, 100, 100])
    }

    @Test func `trace vide, sans altitude ou avec un saut`() {
        #expect(place([], at(0, 0)) == nil)
        let flat = place(profile(track([(0, 0), (1000, 0)], .free, elevations: [nil, nil])), at(100, 0))
        #expect(flat != nil && flat?.passage.elevation == nil)
        let points = profile(track([(0, 0), (1000, 0)]), track([(1000, 0), (9000, 0)], .jump), track([(9000, 0), (10000, 0)]))
        #expect(place(points, at(5000, 0))?.isFar == true)
        expect(place(points, at(9500, 0))?.passage.distance, near: 1500)
    }

    @Test func `aller-retour marché en entier, avec un GPS qui tremble`() {
        expect(place(thereAndBack, at(300, 0))?.passage.distance, near: 300)
        expect(place(thereAndBack, at(300, 0), last: 1650)?.passage.distance, near: 1700)
        let points = thereAndBack
        var follower = TrackFollower()
        for walked in stride(from: 0.0, through: 2000, by: 5) {
            let noise = [9.0, -7, 4, -10, 6][Int(walked / 5) % 5]
            expect(follower.move(along: points, to: at((walked <= 1000 ? walked : 2000 - walked) + noise, -noise, 12))?.passage.distance, near: walked, 55)
        }
    }

    /// Positions vers l'est, places attendues.
    private func walk(_ points: [ElevationProfile.Point], from last: Double? = nil, _ steps: [(Double, Double)], north: Double = 0, accuracy: Double = 5) {
        var follower = TrackFollower(distance: last)
        for (east, wanted) in steps { expect(follower.move(along: points, to: at(east, north, accuracy))?.passage.distance, near: wanted) }
    }

    @Test func `sens de marche`() {
        walk(thereAndBack, [(600, 600), (580, 580), (565, 1435), (400, 1600)]) // suivi lancé sur le retour
        walk(thereAndBack, [300, 312, 290, 308, 288, 300].map { ($0, $0) }, north: 5, accuracy: 12) // arrêt
        walk(thereAndBack, [100, 200, 300, 400, 340, 310].map { ($0, $0) } + [(290, 1710), (200, 1800)]) // demi-tour
        walk(profile(track([(0, 0), (1000, 0)])), [900, 700, 500].map { ($0, $0) }) // à l'envers
    }

    @Test func `détour loin de la trace, puis boucle`() {
        var follower = TrackFollower(distance: 1500)
        expect(follower.move(along: thereAndBack, to: at(480, 0))?.passage.distance, near: 1520)
        #expect(follower.move(along: thereAndBack, to: at(450, 60))?.isFar == true)
        expect(follower.distance, near: 1520)
        expect(follower.move(along: thereAndBack, to: at(400, 0))?.passage.distance, near: 1600)
        let loop = profile(track([(0, 0), (1000, 0), (1000, 1000), (0, 1000), (0, 0)]))
        expect(place(loop, at(0, 0))?.passage.distance, near: 0)
        expect(place(loop, at(0, 0), last: 3950)?.passage.distance, near: 4000)
    }
}
