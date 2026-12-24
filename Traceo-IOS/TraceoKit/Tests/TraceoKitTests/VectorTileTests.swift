import CoreGraphics
import Foundation
import Testing
@testable import TraceoKit

// Chamonix : deux tuiles côte à côte.
private let west = TileID(z: 14, x: 8504, y: 5833)
private let east = TileID(z: 14, x: 8505, y: 5833)

private func fixture(_ id: TileID) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: "\(id.z)-\(id.x)-\(id.y)", withExtension: "pbf", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private func chamonix() throws -> [TileID: VectorTile] {
    [west: try VectorTile(data: fixture(west)), east: try VectorTile(data: fixture(east))]
}

struct VectorTileTests {
    @Test func `une vraie tuile est lue avec ses couches et ses attributs`() throws {
        let tile = try VectorTile(data: fixture(west))
        let roads = try #require(tile.layers["transportation"])
        #expect(roads.extent == 4096)
        let paths = roads.features.filter { $0.type == .line && roads.string("class", of: $0) == "path" }
        #expect(!paths.isEmpty)
        #expect(paths.allSatisfy { $0.parts.allSatisfy { $0.count > 1 } })
    }

    @Test func `une tuile tronquée lève une erreur, sans planter`() throws {
        let data = try fixture(west)
        for length in stride(from: 1, to: data.count, by: 997) {
            _ = try? VectorTile(data: data.prefix(length))
        }
        #expect(throws: VectorTileError.self) { try VectorTile(data: data.prefix(data.count - 1)) }
    }

    @Test func `une tuile vide n'a aucune couche`() throws {
        #expect(try VectorTile(data: Data()).layers.isEmpty)
    }
}

struct TileIDTests {
    @Test func `lieu et tuile parente`() {
        let tile = TileID.containing(latitude: 45.9237, longitude: 6.8694, zoom: 16)
        #expect(tile.ancestor(at: 14).z == 14)
        #expect(tile.ancestor(at: 14).x == tile.x / 4)
        #expect(tile.ancestor(at: 18) == tile)
        #expect(TileID.containing(latitude: 0, longitude: 0, zoom: 1) == TileID(z: 1, x: 1, y: 1))
    }

    @Test func `tuiles de données : les voisines, puis la seule utile une fois agrandie`() {
        #expect(TileRenderer.dataTiles(for: west).count == 9)
        #expect(TileRenderer.dataTiles(for: TileID(z: 0, x: 0, y: 0)) == [TileID(z: 0, x: 0, y: 0)])
        let middle = TileID(z: 17, x: west.x * 8 + 4, y: west.y * 8 + 4)
        #expect(TileRenderer.dataTiles(for: middle) == [west])
    }
}

struct HikingStyleTests {
    @Test func `sommet avec son altitude arrondie, comme sur le web`() {
        #expect(HikingStyle.peakLabel(name: "Mont Blanc", elevation: 4807.8) == "Mont Blanc 4808\u{00A0}m")
        #expect(HikingStyle.peakLabel(name: "Sans altitude", elevation: nil) == "Sans altitude")
    }

    @Test func `largeur : bornée, et croissante entre les paliers`() {
        let width = HikingStyle.size([(10, 1), (14, 5)])
        #expect(width(3) == 1)
        #expect(width(20) == 5)
        #expect(width(12) > 1 && width(12) < 3) // exponentielle, sous la moitié à mi-chemin
    }

    @Test func `nom long coupé aux espaces`() {
        #expect(LabelLayout.wrap("Refuge du Plan de l'Aiguille") == ["Refuge du Plan", "de l'Aiguille"])
        #expect(LabelLayout.wrap("Chamonix-Mont-Blanc") == ["Chamonix-Mont-Blanc"])
    }
}

struct TileRendererTests {
    @Test(arguments: [14, 16, 19]) func `deux tuiles voisines écrivent les mêmes noms sur leur bord commun`(zoom: Int) throws {
        let data = try chamonix()
        let ratio = 1 << (zoom - 14)
        let edge = CGFloat(east.x * ratio) * TileRenderer.tileSize
        var crossing = 0
        for y in west.y * ratio..<(west.y + 1) * ratio {
            func names(_ x: Int) -> Set<String> {
                let area = CGRect(x: CGFloat(x) * TileRenderer.tileSize, y: CGFloat(y) * TileRenderer.tileSize, width: TileRenderer.tileSize, height: TileRenderer.tileSize)
                let labels = LabelLayout.labels(in: area, zoom: zoom, tiles: data, language: "fr")
                    .filter { $0.box.minX < edge && $0.box.maxX > edge }
                return Set(labels.map { "\($0.lines.map(\.text)) \($0.anchor)" })
            }
            let (left, right) = (names(east.x * ratio - 1), names(east.x * ratio))
            #expect(left == right)
            crossing += left.count
        }
        if zoom == 14 { #expect(crossing > 0) }
    }

    @Test func `aucun nom n'en recouvre un autre`() throws {
        let area = CGRect(x: CGFloat(west.x) * TileRenderer.tileSize, y: CGFloat(west.y) * TileRenderer.tileSize, width: TileRenderer.tileSize, height: TileRenderer.tileSize)
        let labels = LabelLayout.labels(in: area, zoom: 14, tiles: try chamonix(), language: "fr")
        #expect(labels.count > 2)
        for (i, a) in labels.enumerated() {
            for b in labels.dropFirst(i + 1) { #expect(!a.box.intersects(b.box)) }
        }
    }

    @Test func `l'image a la taille demandée, et une tuile sans données reste dessinée`() throws {
        let image = try #require(TileRenderer.image(for: west, data: try chamonix(), scale: 3, language: "fr"))
        #expect(image.width == 768 && image.height == 768)
        #expect(TileRenderer.image(for: west, data: [:], scale: 2, language: "fr") != nil)
    }
}

/// Fausse source : compte les appels, et tombe en panne à la demande.
private actor FakeServer {
    var calls: [String] = []
    var status = 200
    func set(status: Int) { self.status = status }

    func respond(_ url: URL) -> (Data, Int) {
        calls.append(url.absoluteString)
        guard status == 200 else { return (Data(), status) }
        return (url.lastPathComponent == "planet" ? Data(#"{"tiles":["https://tuiles.test/2026/{z}/{x}/{y}.pbf"]}"#.utf8) : Data(), 200)
    }
}

struct HikingTileProviderTests {
    /// Vu en mode optimisé seulement (« swift test -c release ») : les données arrivaient vides au dessin.
    @Test func `la tuile téléchargée est bien dessinée, même sans ses voisines`() async throws {
        let data = try fixture(west)
        let source = VectorTileSource(sourceURL: { URL(string: "https://tuiles.test/planet")! }) { url in
            switch url.path() {
            case "/planet": (Data(#"{"tiles":["https://tuiles.test/{z}/{x}/{y}"]}"#.utf8), 200)
            case "/\(west.z)/\(west.x)/\(west.y)": (data, 200)
            default: (Data(), 503)
            }
        }
        let provider = HikingTileProvider(source: source)
        let image = try #require(try await provider.image(for: west, scale: 1, language: "fr"))
        let pixels = try #require(image.dataProvider?.data) as Data
        let colors = Set(stride(from: 0, to: pixels.count, by: 4).map { [pixels[$0], pixels[$0 + 1], pixels[$0 + 2]] })
        #expect(colors.count > 100)
        await #expect(throws: VectorTileSourceError.self) { try await provider.image(for: east, scale: 1, language: "fr") }
    }
}

private let planet = URL(string: "https://tuiles.test/planet")!

struct VectorTileSourceTests {

    @Test func `l'adresse des tuiles et chaque tuile ne sont lues qu'une fois`() async throws {
        let server = FakeServer()
        let source = VectorTileSource(sourceURL: { planet }) { await server.respond($0) }
        async let a = source.tile(TileID(z: 14, x: 1, y: 2))
        async let b = source.tile(TileID(z: 14, x: 1, y: 2))
        async let c = source.tile(TileID(z: 14, x: 3, y: 4))
        _ = try await (a, b, c)
        #expect(await server.calls.sorted() == ["https://tuiles.test/2026/14/1/2.pbf", "https://tuiles.test/2026/14/3/4.pbf", "https://tuiles.test/planet"])
    }

    @Test func `source en panne : erreur, puis nouvel essai`() async throws {
        let server = FakeServer()
        await server.set(status: 503)
        let source = VectorTileSource(sourceURL: { planet }) { await server.respond($0) }
        await #expect(throws: VectorTileSourceError.self) { try await source.tile(TileID(z: 14, x: 1, y: 2)) }
        await server.set(status: 200)
        _ = try await source.tile(TileID(z: 14, x: 1, y: 2))
    }

    @Test func `tuile absente : vide, pas une erreur`() async throws {
        let source = VectorTileSource(sourceURL: { planet }) { url in
            url.lastPathComponent == "planet" ? (Data(#"{"tiles":["https://t.test/{z}/{x}/{y}"]}"#.utf8), 200) : (Data(), 404)
        }
        #expect(try await source.tile(TileID(z: 1, x: 0, y: 0)).layers.isEmpty)
    }

    @Test func `description illisible : erreur`() async {
        let source = VectorTileSource(sourceURL: { planet }) { _ in (Data(#"{"tiles":["https://t.test/fixe"]}"#.utf8), 200) }
        await #expect(throws: VectorTileSourceError.self) { try await source.tile(TileID(z: 1, x: 0, y: 0)) }
    }
}
