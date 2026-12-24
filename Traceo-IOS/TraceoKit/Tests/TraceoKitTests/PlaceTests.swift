import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TraceoKit

struct PlaceTests {
    private static let bivouac = #"{"id":"b","kind":"bivouac","name":"Lac","lat":50.1,"lon":4.6,"elevation":212.6,"creator":{"id":"u","login":"lea"},"pending":false,"communityAt":"2026-12-02T10:00:00.000Z","description":"Près de l'eau","attributes":{"water":"yes","shelter":"no","flat":"unknown","tentCapacity":2},"remarks":"","canEdit":false,"canMove":false,"canDelete":false,"hikes":[{"id":"h","title":"Tour"}],"publicHikes":3,"photos":[{"id":"p1","mine":true,"canDelete":true},{"id":"p2","mine":false,"canDelete":false}],"photoLimit":3,"requests":[{"id":"r","kind":"move","mine":true,"lat":1,"lon":2}],"readOnly":false}"#
    private static let poi = #"{"id":"w","kind":"water","name":"Source","lat":50.1,"lon":4.6,"elevation":null,"creator":{"id":"u","login":null},"pending":true,"remarks":"Gelée l'hiver","canEdit":true,"canMove":true,"photos":[],"photoLimit":3,"requests":[]}"#

    private func client(status: Int = 200, _ body: String, check: @escaping @Sendable (String, String, NSDictionary?) -> Void = { _, _, _ in }) -> APIClient {
        APIClient(server: .standard, token: "t") { request in
            check(request.httpMethod!, request.url!.path(), request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary })
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test func `fiche d'un bivouac et d'un POI`() async throws {
        let sheet = try await client(#"{"bivouac":\#(Self.bivouac)}"#).openPlace(.bivouac, "b")
        #expect(sheet.place.creator == "lea" && !sheet.canEdit && sheet.communityAt == Date(timeIntervalSince1970: 1_796_205_600))
        #expect(sheet.fields.water == .yes && sheet.fields.shelter == .no && sheet.fields.flat == .unknown && sheet.fields.tents == 2 && sheet.fields.elevation == 213)
        #expect(sheet.hikes.map(\.title) == ["Tour"] && sheet.publicHikeCount == 3 && sheet.otherHikeCount == 0)
        #expect(sheet.photos.photos.map(\.canDelete) == [true, false] && !sheet.photos.isFull)
        #expect(sheet.requests.first?.kind == .move && sheet.requests.first?.isMine == true)
        let poi = try await client(#"{"poi":\#(Self.poi)}"#) { method, path, _ in #expect((method, path) == ("GET", "/api/pois/w")) }.openPlace(.water, "w")
        #expect(poi.canEdit && poi.place.creator == nil && poi.fields.remarks == "Gelée l'hiver" && poi.fields.elevation == nil)
    }

    @Test func `création : position, clé et seulement ce qui est rempli`() async throws {
        let key = UUID(), point = Coordinate(latitude: 50.1, longitude: 4.6)
        var fields = PlaceFields(kind: .water)
        #expect(!fields.isValid)
        fields.name = " Source "
        #expect(fields.isValid)
        _ = try await client(status: 201, #"{"poi":\#(Self.poi)}"#) { method, path, body in
            #expect((method, path) == ("POST", "/api/pois"))
            #expect(body == ["type": "water", "name": "Source", "lat": 50.1, "lon": 4.6, "clientId": key.uuidString])
        }.createPlace(fields, at: point, key: key)
        var bivouac = PlaceFields(kind: .bivouac)
        (bivouac.name, bivouac.water, bivouac.tents, bivouac.elevation) = ("Lac", .yes, 2, 300)
        let answer = try await client(#"{"bivouac":\#(Self.bivouac),"reused":true}"#) { _, _, body in
            #expect(body == ["name": "Lac", "attributes": ["water": "yes", "tentCapacity": 2], "elevation": 300, "lat": 50.1, "lon": 4.6, "clientId": key.uuidString, "forTrack": true])
        }.createPlace(bivouac, at: point, key: key, forTrack: true)
        #expect(answer.isReused)
    }

    @Test func `modification : seuls les champs changés partent, un nombre effacé vaut null`() async throws {
        let sheet = try await client(#"{"bivouac":\#(Self.bivouac)}"#).openPlace(.bivouac, "b")
        var fields = sheet.fields
        #expect(!fields.differs(from: sheet.fields))
        (fields.flat, fields.tents, fields.elevation) = (.yes, nil, nil)
        nonisolated(unsafe) let expected: NSDictionary = ["attributes": ["flat": "yes", "tentCapacity": NSNull()], "elevation": NSNull()]
        _ = try await client(#"{"bivouac":\#(Self.bivouac)}"#) { method, path, body in
            #expect((method, path) == ("PATCH", "/api/bivouacs/b") && body == expected)
        }.updatePlace(sheet, to: fields)
        let requests = try await client(status: 201, #"{"request":{},"requests":[{"id":"r","kind":"edit","mine":true}]}"#) { method, path, body in
            #expect((method, path) == ("POST", "/api/bivouacs/b/requests"))
            #expect(body == ["kind": "edit", "changes": expected, "comment": "Vu hier"])
        }.propose(.edit(fields, from: sheet.fields), on: sheet.place, comment: " Vu hier\n")
        #expect(requests.map(\.kind) == [.edit])
        fields.elevation = 9001
        #expect(!fields.isValid)
    }

    @Test func `autres demandes`() {
        #expect(PlaceProposal.move(Coordinate(latitude: 1.5, longitude: 2)).body(comment: "") == ["kind": .text("move"), "lat": .degrees(1.5), "lon": .degrees(2)])
        #expect(PlaceProposal.delete.body(comment: " ") == ["kind": .text("delete")])
        #expect(PlaceProposal.photo("p2").body(comment: "") == ["kind": .text("photo"), "photo": .text("p2")])
    }

    @Test func `moins de 50 m : le nom du point, sauf s'il n'est pas encore public`() async {
        var fields = PlaceFields(kind: .water)
        fields.name = "Source"
        let point = Coordinate(latitude: 1, longitude: 1)
        await #expect(throws: APIError.tooClose(name: "Fontaine")) {
            try await client(status: 409, #"{"error":{"code":"PLACE_TOO_CLOSE","message":"…","near":{"id":"x","kind":"water","name":"Fontaine","lat":1,"lon":1}}}"#).createPlace(fields, at: point, key: UUID())
        }
        await #expect(throws: APIError.tooClose(name: nil)) {
            try await client(status: 409, #"{"error":{"code":"PLACE_TOO_CLOSE","message":"…","hidden":true}}"#).createPlace(fields, at: point, key: UUID())
        }
    }

    @Test func `photo réduite, redressée, sans position ni autre métadonnée`() throws {
        let context = try #require(CGContext(data: nil, width: 3000, height: 1500, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.fill(CGRect(x: 0, y: 0, width: 1500, height: 1500))
        let original = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(original, UTType.heic.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 50.1, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:24 10:00:00"],
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))

        let jpeg = try #require(PhotoFile.prepare(original as Data))
        #expect(jpeg.starts(with: [0xFF, 0xD8, 0xFF]))
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 1024 && properties[kCGImagePropertyPixelHeight] as? Int == 2048)
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect((properties[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] == nil)
        #expect(PhotoFile.prepare(Data("pas une image".utf8)) == nil)
    }
}
