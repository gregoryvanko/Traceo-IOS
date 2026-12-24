import CoreGraphics
import Foundation
import ImageIO

/// Images du fond « Randonnée », prêtes à être affichées par la carte.
public struct HikingTileProvider: Sendable {
    private let source: VectorTileSource

    public init(source: VectorTileSource) {
        self.source = source
    }

    /// Échoue si la tuile de données elle-même manque ; une voisine absente ne coûte que quelques noms.
    @concurrent public func image(for tile: TileID, scale: CGFloat, language: String) async throws -> CGImage? {
        let own = tile.ancestor(at: TileRenderer.maxDataZoom)
        let neighbors = TileRenderer.dataTiles(for: tile).subtracting([own])
        var data: [TileID: VectorTile] = [:]
        try await withThrowingTaskGroup(of: (TileID, VectorTile).self) { group in
            for id in neighbors {
                group.addTask { (id, (try? await source.tile(id)) ?? .empty) }
            }
            data[own] = try await source.tile(own)
            for try await (id, vector) in group { data[id] = vector }
        }
        return TileRenderer.image(for: tile, data: data, scale: scale, language: language)
    }

    /// La même image, au format PNG attendu par MapKit.
    @concurrent public func png(for tile: TileID, scale: CGFloat, language: String) async throws -> Data? {
        guard let image = try await image(for: tile, scale: scale, language: language) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
