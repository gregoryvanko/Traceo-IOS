import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import TraceoKit

/// Mêmes cas que test/marker-layout.test.js de l'application web.
struct MarkerLayoutTests {
    private func size(_ members: [Int]) -> CGSize { members.count == 1 ? CGSize(width: 28, height: 28) : CGSize(width: 88, height: 28) }

    @Test func `deux points éloignés restent séparés, deux proches fusionnent en leur centre`() {
        #expect(MarkerLayout.merge([.zero, CGPoint(x: 60, y: 0)], size: size).count == 2)
        let groups = MarkerLayout.merge([.zero, CGPoint(x: 20, y: 10)], size: size)
        #expect(groups.count == 1)
        #expect(groups[0].box.center == CGPoint(x: 10, y: 5))
        #expect(groups[0].members.count == 2)
    }

    @Test func `deux groupes qui se chevauchent fusionnent`() {
        let groups = MarkerLayout.merge([0, 10, 70, 80].map { CGPoint(x: $0, y: 0) }, size: size)
        #expect(groups.map(\.members.count) == [4])
    }

    @Test(arguments: [5, 50, 400]) func `aucun chevauchement, aucun point perdu, ordre indifférent`(count: Int) {
        var seed = 7
        func random() -> Double { seed = (seed * 16807) % 2147483647; return Double(seed) / 2147483647 }
        let points = (0..<count).map { _ in CGPoint(x: random() * 1400, y: random() * 900) }
        let groups = MarkerLayout.merge(points, size: size)
        for (i, a) in groups.enumerated() { for b in groups[(i + 1)...] { #expect(!a.box.overlaps(b.box)) } }
        #expect(groups.flatMap(\.members).sorted() == Array(0..<count))
        let reversed = MarkerLayout.merge(points.reversed(), size: size).map { Set($0.members.map { count - 1 - $0 }) }
        #expect(Set(reversed) == Set(groups.map { Set($0.members) }))
    }

    @Test(arguments: [28.0, 34.0], [2, 3, 8, 9, 30, 200]) func `les icônes d'un éventail ne se chevauchent pas`(size: Double, count: Int) {
        let spots = MarkerLayout.fanOffsets(count: count, size: size)
        #expect(spots.count == count)
        for (i, a) in spots.enumerated() { for b in spots[(i + 1)...] { #expect(hypot(a.x - b.x, a.y - b.y) >= size) } }
    }

    @Test func `distance d'un toucher à une trace`() {
        let line = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10)]
        #expect(MarkerLayout.distance(from: CGPoint(x: 5, y: 3), to: line) == 3)
        #expect(MarkerLayout.distance(from: CGPoint(x: 13, y: 14), to: line) == 5)
        #expect(MarkerLayout.distance(from: .zero, to: []) == .infinity)
    }
}

struct MapContentTests {
    private func client(_ answers: [String: String], check: @escaping @Sendable (URL) -> Void = { _ in }) -> APIClient {
        APIClient(server: .standard, token: "t") { request in
            check(request.url!)
            return (Data(answers[request.url!.path()]!.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }
    private let area = BoundingBox(west: 4.5, south: 50, east: 4.75, north: 50.25)

    @Test func `traces de la zone`() async throws {
        let body = #"{"hikes":[{"id":"1","title":"Boucle","owner":"u","author":{"id":"u","login":null},"mine":false,"createdAt":"2026-12-01","distance":1200.5,"ascent":80,"stageCount":2,"line":[[4.6,50.1],[4.61,50.11],[4.6001,50.1]]}],"truncated":true}"#
        let answer = try await client(["/api/hikes": body]) {
            #expect($0.query() == "bbox=4.50000,50.00000,4.75000,50.25000&stages=2,")
        }.hikes(in: area, ranges: ["stages": "2,"], startsOnly: false)
        let hike = try #require(answer.items.first)
        #expect(answer.isTruncated)
        #expect(hike.author == nil && !hike.isMine && hike.isLoop)
        #expect(hike.start == Coordinate(latitude: 50.1, longitude: 4.6))
    }

    @Test func `départs seulement`() async throws {
        let body = #"{"hikes":[{"id":"1","title":"A","author":{"id":"u","login":"lea"},"mine":true,"distance":0,"ascent":0,"stageCount":0,"point":[4.6,50.1]}],"truncated":false}"#
        let hikes = try await client(["/api/hikes": body]) { #expect($0.query()?.contains("markers=1") == true) }.hikes(in: area, startsOnly: true).items
        #expect(hikes[0].line.isEmpty && hikes[0].start.latitude == 50.1 && hikes[0].author == "lea" && !hikes[0].isLoop)
    }

    @Test func `bivouacs et POI réunis`() async throws {
        let places = try await client([
            "/api/bivouacs": #"{"bivouacs":[{"id":"b","kind":"bivouac","name":"Lac","lat":50.1,"lon":4.6,"elevation":null,"creator":{"id":"u","login":"lea"},"pending":true,"updatedAt":"2026-12-02T10:00:00.000Z"}],"truncated":false}"#,
            "/api/pois": #"{"pois":[{"id":"p","kind":"water","name":"Source","lat":50.2,"lon":4.7,"elevation":312.4,"creator":{"id":"v","login":null},"pending":false,"updatedAt":"2026-12-01T10:00:00.000Z"}],"truncated":true}"#,
        ]).places(in: area)
        #expect(places.isTruncated)
        #expect(places.items.map(\.kind) == [.bivouac, .water])
        #expect(places.items[0].isPending && places.items[0].elevation == nil && places.items[1].creator == nil)
    }

    @Test func `recherche de lieu : texte encodé, étendue facultative`() async throws {
        let body = #"{"places":[{"label":"Dinant","lat":50.26,"lon":4.91,"layer":"locality","bbox":[4.8,50.2,5,50.3]},{"label":"Refuge","lat":45.9,"lon":6.9,"layer":"venue"}]}"#
        let found = try await client(["/api/geocode": body]) {
            #expect($0.query() == "lang=fr&lat=50.5000&lon=4.6000&q=L%C3%A9a%20%26%20Co%2B1")
        }.findPlaces("Léa & Co+1", near: Coordinate(latitude: 50.5, longitude: 4.6), language: "fr")
        #expect(found[0].area == BoundingBox(west: 4.8, south: 50.2, east: 5, north: 50.3) && found[1].area == nil)
    }

    @Test func `trace complète`() async throws {
        let body = #"{"hike":{"id":"1","segments":[{"mode":"routed","coordinates":[[4,50,120],[4.1,50.1,null]]},{"mode":"jump","coordinates":[[4.1,50.1],[5,51]]},{"mode":"routed","status":"pending"}]}}"#
        let track = try await client(["/api/hikes/1": body]).track(ofHike: "1")
        #expect(track.points.count == 4 && track.segments.map(\.isJump) == [false, true, false])
        #expect(BoundingBox(around: track.points) == BoundingBox(west: 4, south: 50, east: 5, north: 51))
    }

    @Test func `filtres : unités de l'API et saisies refusées`() throws {
        var ranges = HikeRanges()
        #expect(ranges.isEmpty)
        #expect(try ranges.parameters().isEmpty)
        ranges.distance = .init(min: 12.5, max: 30)
        ranges.ascent.max = 800
        #expect(try ranges.parameters() == ["distance": "12500,30000", "ascent": ",800"])
        ranges.stages = .init(min: 3, max: 2)
        #expect(throws: HikeRanges.Problem.inverted) { try ranges.parameters() }
        ranges.stages = .init(min: -1)
        #expect(throws: HikeRanges.Problem.invalidNumber) { try ranges.parameters() }
    }

    @Test func `au-delà du zoom servi, la tuile est découpée`() throws {
        // Quatre couleurs : le quart demandé doit remplir toute la tuile.
        let context = CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for (color, x, y) in [([1, 0, 0, 1], 0, 128), ([0, 1, 0, 1], 128, 128), ([0, 0, 1, 1], 0, 0), ([1, 1, 1, 1], 128, 0)] as [([CGFloat], Int, Int)] {
            context.setFillColor(CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: color)!)
            context.fill(CGRect(x: x, y: y, width: 128, height: 128))
        }
        let png = NSMutableData()
        let destination = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))

        let parent = TileID(z: 17, x: 10, y: 20)
        for (x, y, expected) in [(20, 40, [255, 0, 0]), (21, 40, [0, 255, 0]), (20, 41, [0, 0, 255]), (21, 41, [255, 255, 255])] as [(Int, Int, [UInt8])] {
            let data = try RasterTileProvider.crop(png as Data, from: parent, to: TileID(z: 18, x: x, y: y))
            let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil)!
            let check = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            check.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let pixel = check.data!.assumingMemoryBound(to: UInt8.self)
            for channel in 0..<3 { #expect(abs(Int(pixel[channel]) - Int(expected[channel])) < 12) }
        }
    }
}
