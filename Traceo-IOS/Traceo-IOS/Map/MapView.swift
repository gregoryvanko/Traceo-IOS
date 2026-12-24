import MapKit
import SwiftUI
import TraceoKit

/// Centre et zoom, au sens des cartes en tuiles (zoom 14 : un village).
struct MapViewpoint {
    var center: CLLocationCoordinate2D
    var zoom: Double

    /// Au tout premier lancement, la Belgique (A-07).
    static let belgium = MapViewpoint(center: .init(latitude: 50.6, longitude: 4.6), zoom: 7)

    #if DEBUG
    /// Pour les captures : lancer l'app avec « -viewpoint 45.92,6.87,14 ».
    static var launch: MapViewpoint? {
        let parts = UserDefaults.standard.string(forKey: "viewpoint")?.split(separator: ",").compactMap { Double($0) } ?? []
        guard parts.count == 3 else { return nil }
        return MapViewpoint(center: .init(latitude: parts[0], longitude: parts[1]), zoom: parts[2])
    }
    #else
    static let launch: MapViewpoint? = nil
    #endif
}

struct MapView: UIViewRepresentable {
    let model: MapModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> MKMapView {
        let map = ViewpointMapView()
        map.pendingViewpoint = .launch ?? .belgium
        map.delegate = context.coordinator
        // Les noms sont écrits dans les tuiles : la carte reste au nord et à plat, comme sur le web.
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsCompass = false
        map.pointOfInterestFilter = .excludingAll
        map.overrideUserInterfaceStyle = .light // le fond « Randonnée » est clair
        map.cameraZoomRange = MKMapView.CameraZoomRange(minCenterCoordinateDistance: 200)
        context.coordinator.addBackgroundIfNeverRendered(to: map)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        if context.coordinator.reloads != model.reloads {
            context.coordinator.reloads = model.reloads
            context.coordinator.tileRenderer?.reloadData()
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var reloads = 0
        private(set) var tileRenderer: MKTileOverlayRenderer?
        private let model: MapModel

        init(model: MapModel) { self.model = model }

        // Le fond n'est ajouté qu'après le premier rendu de MapKit : les tuiles livrées plus tôt sont
        // perdues, et la carte garde des trous (mesuré au lot 0, iOS 27.3).
        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) { addBackground(to: mapView) }

        /// Secours si MapKit n'annonce jamais ce rendu, sans réseau par exemple.
        func addBackgroundIfNeverRendered(to map: MKMapView) {
            Task { [weak self, weak map] in
                try? await Task.sleep(for: .seconds(2))
                if let map { self?.addBackground(to: map) }
            }
        }

        private func addBackground(to map: MKMapView) {
            guard tileRenderer == nil else { return }
            let language = Bundle.main.preferredLocalizations.first == "en" ? "en" : "fr"
            let overlay = HikingTileOverlay(provider: model.tiles, language: language) { [weak model] succeeded in
                Task { @MainActor in model?.backgroundLoaded(succeeded) }
            }
            tileRenderer = MKTileOverlayRenderer(tileOverlay: overlay)
            map.addOverlay(overlay, level: .aboveLabels)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            if let tileRenderer, tileRenderer.overlay === overlay { return tileRenderer }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}

/// Le zoom dépend de la taille de la vue, connue seulement à la première mise en page.
private final class ViewpointMapView: MKMapView {
    var pendingViewpoint: MapViewpoint?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let viewpoint = pendingViewpoint, bounds.width > 0, bounds.height > 0 else { return }
        pendingViewpoint = nil
        let scale = MKMapSize.world.width / (TileRenderer.tileSize * pow(2, viewpoint.zoom))
        let size = MKMapSize(width: bounds.width * scale, height: bounds.height * scale)
        let center = MKMapPoint(viewpoint.center)
        setVisibleMapRect(MKMapRect(origin: MKMapPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), size: size), animated: false)
    }
}
