import Foundation
import Observation
import TraceoKit

/// État de la carte partagé entre l'écran et la vue MapKit.
@Observable final class MapModel {
    /// Source du fond injoignable : la carte garde ce qu'elle montre déjà.
    private(set) var isBackgroundFailing = false
    /// Augmente à chaque demande de rechargement du fond.
    private(set) var reloads = 0

    @ObservationIgnored let tiles: HikingTileProvider

    init() {
        let configuration = URLSessionConfiguration.default
        // OpenFreeMap et OSM demandent une application identifiable.
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        configuration.httpAdditionalHeaders = ["User-Agent": "Traceo-iOS/\(version)"]
        configuration.urlCache = URLCache(memoryCapacity: 16_000_000, diskCapacity: 200_000_000)
        configuration.timeoutIntervalForRequest = 20
        // Lot 1 : l'adresse viendra du serveur choisi (GET /api/map).
        let source = URL(string: "https://tiles.openfreemap.org/planet")!
        tiles = HikingTileProvider(source: VectorTileSource(sourceURL: source, session: URLSession(configuration: configuration)))
    }

    func backgroundLoaded(_ succeeded: Bool) {
        if isBackgroundFailing == succeeded { isBackgroundFailing = !succeeded }
    }

    func reloadBackground() {
        isBackgroundFailing = false
        reloads += 1
    }
}
