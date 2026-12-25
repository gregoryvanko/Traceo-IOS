import CoreLocation
import Observation
import SwiftUI
import TraceoKit

/// Randonnée suivie sur le terrain (C-10, C-13, C-20, C-23). La position reste en mémoire.
@Observable final class Following {
    let hike: SelectedHike
    /// Copie de l'appareil : carte, bivouacs et POI en viennent.
    let pack: OfflinePack?
    private(set) var savedPlaces: [PlaceSheet]
    private(set) var place: TrackFollower.Place?
    private(set) var position: Coordinate?
    /// Signal perdu ou écran rallumé : la dernière position n'est plus sûre.
    private(set) var isStale = false
    @ObservationIgnored private var follower: TrackFollower
    @ObservationIgnored private let userID: String
    @ObservationIgnored private var written: Double?

    init(_ hike: SelectedHike, pack: OfflinePack?, savedPlaces: [PlaceSheet], userID: String, distance: Double?) {
        (self.hike, self.pack, self.savedPlaces, self.userID) = (hike, pack, savedPlaces, userID)
        follower = TrackFollower(distance: distance)
        remember()
    }

    func moved(to location: CLLocation) {
        guard location.horizontalAccuracy >= 0 else { return }
        let at = Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        position = at
        isStale = false
        place = follower.move(along: hike.focus?.opened.profile.points ?? [], to: Position(at, accuracy: location.horizontalAccuracy))
        if abs((follower.distance ?? 0) - (written ?? 0)) >= 50 { remember() }
    }

    /// Point créé ou modifié en chemin : à retrouver si le réseau se perd.
    func keep(_ sheet: PlaceSheet) {
        guard pack != nil else { return }
        if let index = savedPlaces.firstIndex(where: { $0.place.id == sheet.place.id }) { savedPlaces[index] = sheet } else { savedPlaces.append(sheet) }
    }

    func forget(_ placeID: String) { savedPlaces.removeAll { $0.place.id == placeID } }

    func signalLost() { if position != nil { isStale = true } }

    private func remember() {
        written = follower.distance
        FollowMemory.saved = FollowMemory(userID: userID, hikeID: hike.id, distance: follower.distance)
    }
}

/// Gardé pour reprendre après un arrêt de l'app : la randonnée et le kilomètre atteint, jamais la position.
struct FollowMemory: Codable {
    let userID: String
    let hikeID: String
    let distance: Double?

    static var saved: FollowMemory? {
        get { UserDefaults.standard.data(forKey: "follow").flatMap { try? JSONDecoder().decode(Self.self, from: $0) } }
        set {
            if let newValue { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "follow") } else { UserDefaults.standard.removeObject(forKey: "follow") }
        }
    }
}

extension EnvironmentValues {
    /// C-20 : en suivi, pas de communauté dans les fiches ; seuls mes points se modifient.
    @Entry var isFollowing = false
}

/// Kilomètres parcourus et restants (C-23), toujours visibles en suivi.
struct FollowBar: View {
    let following: Following
    @ScaledMetric(relativeTo: .headline) private var ring = 50.0

    var body: some View {
        HStack(spacing: 14) {
            Circle().stroke(.primary.opacity(0.12), lineWidth: 5)
                .overlay {
                    Circle().trim(from: 0, to: Double(percent ?? 0) / 100).stroke(Color.accentColor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .overlay { Text(percent.map { Double($0) / 100 }?.formatted(.percent.precision(.fractionLength(0))) ?? "–").font(.caption.weight(.semibold).monospacedDigit()) }
                .frame(width: ring, height: ring)
            VStack(alignment: .leading, spacing: 2) {
                if let place = following.place {
                    Text("\(Figures.km(place.passage.distance)) parcourus").font(.headline)
                    Text("\(Figures.km(place.left)) restants").foregroundStyle(.secondary)
                    if place.isFar { Label("Loin de la trace", systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.red) }
                } else {
                    Text("Suivi en cours").font(.headline)
                    Text("Position pas encore connue").foregroundStyle(.secondary)
                }
            }
            .font(.subheadline.monospacedDigit())
            .opacity(following.isStale ? 0.5 : 1)
            Spacer(minLength: 0)
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .padding(.vertical, 10)
        .glassEffect(in: .rect(cornerRadius: 24))
        .frame(maxWidth: 420)
        .accessibilityElement(children: .combine)
    }

    private var percent: Int? { following.place?.percent }
}
