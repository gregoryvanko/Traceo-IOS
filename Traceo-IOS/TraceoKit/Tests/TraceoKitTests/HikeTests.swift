import Foundation
import Testing
@testable import TraceoKit

struct HikeTests {
    private struct Reference: Decodable {
        struct Stats: Decodable { let distance, ascent, descent: Int; let minElevation, maxElevation: Int?
            var stats: TrackStats { TrackStats(distance: distance, ascent: ascent, descent: descent, minElevation: minElevation, maxElevation: maxElevation) }
        }
        struct Expected: Decodable {
            struct Stage: Decodable { let name, note: String; let from, to: Int; let stop, bivouac: String?; let stats: Stats }
            let stats: Stats, points: [[Double]], stages: [Stage]
        }
        let hike: Hike, expected: Expected
    }
    private func reference() throws -> Reference {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/hike-stats", withExtension: "json"))
        return try JSONDecoder().decode(Reference.self, from: Data(contentsOf: url))
    }
    private func segments(_ json: String) throws -> [Hike.Segment] { try JSONDecoder().decode([Hike.Segment].self, from: Data(json.utf8)) }

    @Test func `mêmes chiffres que l'application web`() throws {
        let reference = try reference(), opened = OpenedHike(reference.hike)
        #expect(opened.stats == reference.expected.stats.stats)
        #expect(opened.profile.points.count == reference.expected.points.count)
        for (point, expected) in zip(opened.profile.points, reference.expected.points) {
            #expect(abs(point.distance - expected[0]) < 1e-6 && abs(point.elevation! - expected[1]) < 1e-9)
        }
        #expect(opened.stages.count == reference.expected.stages.count)
        for (stage, expected) in zip(opened.stages, reference.expected.stages) {
            #expect(stage.name == expected.name && stage.note == expected.note && stage.stop?.rawValue == expected.stop)
            #expect(stage.range == expected.from...expected.to)
            #expect(stage.stats == expected.stats.stats)
        }
        #expect(opened.stages[0].bivouac?.name == "Clairière" && opened.stages[2].bivouac == nil)
        #expect(reference.hike.isPublic && !reference.hike.isMine && reference.hike.author == "lea")
        #expect(reference.hike.publishedAt == Date(timeIntervalSince1970: 1_797_760_800))
    }

    @Test func `sans altitude, sans trace`() throws {
        let flat = ElevationProfile(try segments(#"[{"mode":"free","coordinates":[[4,50],[4.01,50,null]]}]"#))
        #expect(!flat.hasElevation && flat.stats().distance > 700 && flat.stats().minElevation == nil)
        let empty = ElevationProfile([])
        #expect(empty.stats() == TrackStats() && empty.index(atDistance: 3) == nil && empty.sampled().isEmpty)
        let json = #"{"id":"1","title":"Vide","waypoints":[],"segments":[],"bivouacs":[]}"#
        #expect(OpenedHike(try JSONDecoder().decode(Hike.self, from: Data(json.utf8))).stages.isEmpty)
        // Un seul point posé.
        let one = #"{"id":"1","title":"Un","waypoints":[{"lat":50,"lon":4,"stop":null,"bivouac":null}],"segments":[]}"#
        #expect(OpenedHike(try JSONDecoder().decode(Hike.self, from: Data(one.utf8))).stages.isEmpty)
        // Deux points, segment pas encore calculé.
        let pending = #"{"id":"1","title":"Deux","waypoints":[{"lat":50,"lon":4},{"lat":50.1,"lon":4}],"segments":[{"mode":"routed","coordinates":[]}]}"#
        #expect(OpenedHike(try JSONDecoder().decode(Hike.self, from: Data(pending.utf8))).stages.isEmpty)
    }

    @Test func `profil : échantillon, point le plus proche, lignes coupées aux sauts`() throws {
        let profile = ElevationProfile(try segments(#"[{"mode":"routed","coordinates":[[4,50,1],[4.01,50,2],[4.02,50,3]]},{"mode":"jump","coordinates":[[4.02,50,3],[5,51,900]]},{"mode":"routed","coordinates":[[5,51,900],[5.01,51,901]]}]"#))
        #expect(profile.points.count == 5 && profile.stats().ascent == 0)
        #expect(profile.points[2].distance == profile.points[3].distance)
        #expect(profile.lines(in: 0...4).map(\.count) == [3, 2])
        #expect(profile.sampled(limit: 2) == [0, 3, 4])
        #expect(profile.index(atDistance: -1) == 0 && profile.index(atDistance: 1e9) == 4)
        #expect(profile.index(atDistance: profile.points[1].distance + 10) == 1 && profile.index(atDistance: profile.points[1].distance - 10) == 1)
    }

    private func client(_ path: String, _ body: String, headers: [String: String] = [:], query: String? = nil) -> APIClient {
        APIClient(server: .standard, token: "t") { request in
            #expect(request.url?.path() == path && request.url?.query() == query)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!)
        }
    }

    @Test func `mes enregistrements`() async throws {
        let hikes = try await client("/api/hikes", #"{"hikes":[{"id":"1","title":"A","visibility":"private","distance":0,"ascent":0,"stageCount":0,"updatedAt":"2026-12-24T10:00:00.000Z"}]}"#, query: "sort=title").myHikes(sortedBy: .title)
        #expect(hikes[0].stageCount == 0 && !hikes[0].isPublic && hikes[0].updatedAt != nil)
        let places = try await client("/api/account/places", #"{"places":[{"id":"b","kind":"bivouac","name":"Lac","lat":50,"lon":4,"creator":{"id":"u"},"hikes":2,"updatedAt":"2026-12-24T10:00:00.000Z"},{"id":"p","kind":"water","name":"S","lat":50,"lon":4,"creator":{"id":"u"}}],"truncated":true}"#).myPlaces()
        #expect(places.items.map(\.hikeCount) == [2, 0] && places.isTruncated)
        let favorites = try await client("/api/account/favorites", #"{"favorites":[{"kind":"hike","id":"1","title":"A","visibility":"public","distance":5,"ascent":1,"author":{"id":"u","login":"lea"}},{"kind":"danger","id":"p","name":"S","lat":50,"lon":4,"creator":{"id":"u"},"author":{"id":"u","login":null}}]}"#).favorites()
        guard case .hike(let hike) = favorites[0], case .place(let place) = favorites[1] else { Issue.record("sortes"); return }
        #expect(hike.author == "lea" && place.kind == .danger && place.creator == nil)
    }

    @Test func `export GPX : nom du serveur, jamais un chemin`() async throws {
        let path = "/api/hikes/1/gpx"
        let file = try await client(path, "<gpx/>", headers: ["Content-Disposition": #"attachment; filename="lesse.gpx""#], query: "format=tracks&lang=fr&stage=1").exportGPX(ofHike: "1", format: .tracks, stage: 1, language: "fr")
        #expect(file.name == "lesse.gpx" && file.data == Data("<gpx/>".utf8))
        let odd = try await client(path, "x", headers: ["Content-Disposition": #"attachment; filename="../../x.sh""#], query: "format=files&lang=en").exportGPX(ofHike: "1", format: .files, language: "en")
        #expect(odd.name == "traceo.zip")
    }
}
