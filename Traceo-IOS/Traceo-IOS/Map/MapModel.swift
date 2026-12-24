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

    init(api: APIClient) {
        let configuration = URLSessionConfiguration.default
        // OpenFreeMap et OSM demandent une application identifiable.
        configuration.httpAdditionalHeaders = ["User-Agent": Session.userAgent]
        configuration.urlCache = URLCache(memoryCapacity: 16_000_000, diskCapacity: 200_000_000)
        configuration.timeoutIntervalForRequest = 20
        // Le serveur choisi donne l'adresse de la source ; les tuiles en viennent directement (C-22).
        tiles = HikingTileProvider(source: VectorTileSource(session: URLSession(configuration: configuration)) {
            try await api.vectorTilesURL()
        })
    }

    func backgroundLoaded(_ succeeded: Bool) {
        if isBackgroundFailing == succeeded { isBackgroundFailing = !succeeded }
    }

    func reloadBackground() {
        isBackgroundFailing = false
        reloads += 1
    }
}
