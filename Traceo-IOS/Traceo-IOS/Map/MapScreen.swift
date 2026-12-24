import SwiftUI

/// Lot 0 : la carte seule, avec le fond « Randonnée ».
struct MapScreen: View {
    @State private var model = MapModel()

    var body: some View {
        MapView(model: model)
            .ignoresSafeArea()
            .overlay(alignment: .top) {
                if model.isBackgroundFailing {
                    HStack {
                        Text("Fond de carte indisponible.")
                        Button("Réessayer") { model.reloadBackground() }
                            .bold()
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect()
                    .padding()
                }
            }
            .overlay(alignment: .bottomTrailing) {
                // T-03 : mentions demandées par la source, toujours visibles.
                Text("[OpenFreeMap](https://openfreemap.org) [© OpenMapTiles](https://www.openmaptiles.org/) Data from [OpenStreetMap](https://www.openstreetmap.org/copyright)")
                    .font(.caption2)
                    .foregroundStyle(.black)
                    .tint(.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.8), in: .rect(cornerRadius: 4))
                    .environment(\.colorScheme, .light)
                    .padding(.trailing, 8)
                    .padding(.bottom, 24) // laisse visible le lien « Mentions légales » de MapKit
            }
    }
}

#Preview {
    MapScreen()
}
