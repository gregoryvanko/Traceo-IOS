import CoreGraphics
import Foundation
import ImageIO

/// Fonds en images : OSM, OpenTopoMap et satellite Esri (A-04). Affichage seul, jamais de pré-téléchargement.
public enum RasterSource: String, CaseIterable, Sendable {
    case osm, topo, satellite

    /// Zoom le plus fin servi ; au-delà, la tuile est agrandie.
    public var maxZoom: Int {
        switch self {
        case .osm: 19
        case .topo: 17
        case .satellite: 18
        }
    }

    public func url(for tile: TileID) -> URL {
        switch self {
        case .osm: URL(string: "https://tile.openstreetmap.org/\(tile.z)/\(tile.x)/\(tile.y).png")!
        case .topo: URL(string: "https://\(["a", "b", "c"][(tile.x + tile.y) % 3]).tile.opentopomap.org/\(tile.z)/\(tile.x)/\(tile.y).png")!
        case .satellite: URL(string: "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/\(tile.z)/\(tile.y)/\(tile.x)")!
        }
    }
}

public struct RasterTileProvider: Sendable {
    private let session: URLSession

    /// `session` doit identifier l'application : les trois sources le demandent.
    public init(session: URLSession) { self.session = session }

    @concurrent public func data(for tile: TileID, source: RasterSource) async throws -> Data {
        let served = tile.z > source.maxZoom ? tile.ancestor(at: source.maxZoom) : tile
        let (data, response) = try await session.data(from: source.url(for: served))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return served == tile ? data : try Self.crop(data, from: served, to: tile)
    }

    /// Part de la tuile servie que couvre une tuile plus fine.
    static func crop(_ data: Data, from served: TileID, to tile: TileID) throws -> Data {
        guard let image = CGImageSourceCreateWithData(data as CFData, nil).flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }) else {
            throw URLError(.cannotDecodeContentData)
        }
        let parts = 1 << (tile.z - served.z)
        let side = CGFloat(image.width) / CGFloat(parts)
        let area = CGRect(x: CGFloat(tile.x - served.x * parts) * side, y: CGFloat(tile.y - served.y * parts) * side, width: side, height: side)
        let output = NSMutableData()
        guard let context = CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil)
        else { throw URLError(.cannotDecodeContentData) }
        // Le dessin part du bas, les tuiles du haut.
        let scale = 256 / side
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(
            x: -area.minX * scale, y: -(CGFloat(image.height) - area.maxY) * scale,
            width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale
        ))
        guard let result = context.makeImage() else { throw URLError(.cannotDecodeContentData) }
        CGImageDestinationAddImage(destination, result, nil)
        guard CGImageDestinationFinalize(destination) else { throw URLError(.cannotDecodeContentData) }
        return output as Data
    }
}
