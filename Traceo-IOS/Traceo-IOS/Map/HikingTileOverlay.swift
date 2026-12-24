import MapKit
import Synchronization
import TraceoKit

/// Fond de la carte, qui sait si MapKit lui a déjà demandé une tuile.
nonisolated class BackgroundOverlay: MKTileOverlay {
    private let asked = Atomic(false)
    var wasAsked: Bool { asked.load(ordering: .relaxed) }
    fileprivate func noteRequest() { asked.store(true, ordering: .relaxed) }
}

/// Fond « Randonnée » pour MapKit : chaque tuile est dessinée sur l'appareil, à la définition de l'écran.
nonisolated final class HikingTileOverlay: BackgroundOverlay {
    private let provider: HikingTileProvider
    private let language: String
    private let onResult: @Sendable (_ succeeded: Bool) -> Void

    init(provider: HikingTileProvider, language: String, onResult: @escaping @Sendable (_ succeeded: Bool) -> Void) {
        self.provider = provider
        self.language = language
        self.onResult = onResult
        super.init(urlTemplate: nil)
        canReplaceMapContent = true
        tileSize = CGSize(width: TileRenderer.mapTileSize, height: TileRenderer.mapTileSize)
        minimumZ = 0
        maximumZ = 20
    }

    override func loadTile(at path: MKTileOverlayPath) async throws -> Data {
        noteRequest()
        let tile = TileID(z: path.z, x: path.x, y: path.y)
        do {
            guard let data = try await provider.png(for: tile, scale: path.contentScaleFactor, language: language) else {
                throw CocoaError(.coderInvalidValue)
            }
            onResult(true)
            return data
        } catch {
            // Tuile abandonnée parce que la carte a bougé : pas une panne.
            if !Task.isCancelled, (error as? URLError)?.code != .cancelled, !(error is CancellationError) { onResult(false) }
            throw error
        }
    }
}

/// Fond en images : OSM, OpenTopoMap ou satellite.
nonisolated final class RasterTileOverlay: BackgroundOverlay {
    private let provider: RasterTileProvider
    private let source: RasterSource
    private let onResult: @Sendable (_ succeeded: Bool) -> Void

    init(provider: RasterTileProvider, source: RasterSource, onResult: @escaping @Sendable (_ succeeded: Bool) -> Void) {
        self.provider = provider
        self.source = source
        self.onResult = onResult
        super.init(urlTemplate: nil)
        canReplaceMapContent = true
        tileSize = CGSize(width: 360, height: 360)
        minimumZ = 0
        maximumZ = 20
    }

    override func loadTile(at path: MKTileOverlayPath) async throws -> Data {
        noteRequest()
        do {
            let data = try await provider.data(for: TileID(z: path.z, x: path.x, y: path.y), source: source)
            onResult(true)
            return data
        } catch {
            if !Task.isCancelled, (error as? URLError)?.code != .cancelled, !(error is CancellationError) { onResult(false) }
            throw error
        }
    }
}
