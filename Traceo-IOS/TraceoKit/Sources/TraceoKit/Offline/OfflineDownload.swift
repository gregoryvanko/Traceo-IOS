import Foundation

/// Mise hors ligne d'une randonnée (C-02 à C-04). Chaque fichier est gardé dès son arrivée : après une coupure,
/// seuls les manquants sont redemandés. Port de public/js/offline-download.js.
public struct OfflineDownload: Sendable {
    /// Conditions d'OpenFreeMap, par téléchargement lancé par l'utilisateur (C-22).
    public struct Limits: Sendable {
        var tiles = 3000
        var bytes = 50_000_000
        public static let standard = Limits()
        /// Place laissée aux tuiles déjà demandées quand la limite de poids approche.
        var stopBytes: Int { bytes - min(parallel * 1_000_000, bytes / 2) }
    }
    public enum Problem: Error, Equatable { case map, incomplete }
    public enum Outcome: Equatable, Sendable {
        case ready
        /// Limite atteinte : l'utilisateur lance la suite.
        case more
    }

    static let parallel = 4
    private static let attempts = 3

    let store: OfflineStore
    let userID: String
    let template: String
    let withPhotos: Bool
    let fetchTile: VectorTileSource.Fetch
    let fetchPhoto: @Sendable (Place, String, PlacePhoto.Size) async throws -> Data
    var limits = Limits.standard
    var retryDelay = Duration.seconds(1)

    public init(store: OfflineStore, userID: String, template: String, withPhotos: Bool, fetchTile: @escaping VectorTileSource.Fetch, fetchPhoto: @escaping @Sendable (Place, String, PlacePhoto.Size) async throws -> Data) {
        (self.store, self.userID, self.template, self.withPhotos) = (store, userID, template, withPhotos)
        (self.fetchTile, self.fetchPhoto) = (fetchTile, fetchPhoto)
    }

    private enum Item: Sendable {
        case tile(TileID)
        case photo(Place, String, PlacePhoto.Size)
        var name: String {
            switch self {
            case .tile(let tile): OfflineStore.tileName(tile)
            case .photo(_, let id, let size): OfflineStore.photoName(id, size)
            }
        }
        var isTile: Bool { if case .tile = self { true } else { false } }
    }

    /// Ce qui reste à prendre, partagé entre les quatre demandes simultanées.
    private actor Queue {
        private var items: ArraySlice<Item>
        private let limits: Limits
        private var tiles = 0, bytes = 0
        private(set) var done: Int

        init(_ items: [Item], done: Int, limits: Limits) { (self.items, self.done, self.limits) = (items[...], done, limits) }

        func next() -> Item? { items.popFirst() }
        func mayFetchTile() -> Bool {
            guard tiles < limits.tiles, bytes <= limits.stopBytes else { return false }
            tiles += 1
            return true
        }
        func finished(_ item: Item, fetched: Int?) -> Int {
            if item.isTile { bytes += fetched ?? 0 }
            done += 1
            return done
        }
    }

    /// `plan` : la réponse du serveur, gardée telle quelle. En cas d'erreur, le paquet inachevé reste, à reprendre.
    @concurrent public func run(plan data: Data, onProgress: @escaping @Sendable (_ done: Int, _ total: Int) -> Void) async throws -> Outcome {
        let plan = try JSONDecoder().decode(OfflinePlan.self, from: data)
        let known = store.packs().filter { $0.hikeID == plan.hike.id && $0.userID == userID }
        // Reprise du paquet inachevé, sauf si la source a changé la date de sa carte : jamais deux mélangées.
        let partial = known.first { $0.status == .partial && $0.template == template && $0.withPhotos == withPhotos }
        var pack = OfflinePack(
            key: partial?.key ?? "\(plan.hike.id)-\(UUID().uuidString.prefix(8))", hikeID: plan.hike.id, userID: userID, title: plan.hike.title,
            distance: plan.distance, ascent: plan.ascent, version: plan.version, template: template, withPhotos: withPhotos
        )
        try store.save(pack)
        try store.save(plan: data, pack.key)
        for old in known where old.status == .partial && old.key != pack.key { store.delete(old.key) }

        var items = plan.tiles.map(Item.tile)
        if withPhotos {
            for sheet in plan.places { for photo in sheet.photos.photos { items += [.photo(sheet.place, photo.id, .thumb), .photo(sheet.place, photo.id, .full)] } }
        }
        let wanted = Set(items.map(\.name)), kept = store.names(pack.key)
        for name in kept.subtracting(wanted) { store.remove(name, pack.key) }
        // Mise à jour : ce que l'ancien paquet a déjà n'est pas redemandé.
        let previous = known.first { $0.status == .ready }
        let reusable = previous.map { store.names($0.key) } ?? []

        let done = kept.intersection(wanted).count, total = wanted.count, key = pack.key
        let queue = Queue(items.filter { !kept.contains($0.name) }, done: done, limits: limits)
        onProgress(done, total)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<Self.parallel {
                group.addTask {
                    while let item = await queue.next() {
                        var content: Data?, fetched: Int?
                        if let previous, reusable.contains(item.name), !item.isTile || previous.template == template { content = store.read(item.name, previous.key) }
                        if content == nil {
                            if item.isTile { guard await queue.mayFetchTile() else { return } }
                            content = try await fetch(item)
                            fetched = content?.count
                        }
                        try Task.checkCancellation()
                        try store.write(content ?? Data(), item.name, key)
                        onProgress(await queue.finished(item, fetched: fetched), total)
                    }
                }
            }
            try await group.waitForAll()
        }
        guard await queue.done == total else { return .more }

        let found = store.measure(key)
        guard found.count == total else { throw Problem.incomplete }
        (pack.count, pack.bytes, pack.status, pack.savedAt) = (found.count, found.bytes, .ready, .now)
        try store.save(pack)
        for old in known where old.key != key { store.delete(old.key) }
        return .ready
    }

    private func fetch(_ item: Item) async throws -> Data {
        for attempt in 1... {
            try Task.checkCancellation()
            do {
                switch item {
                case .photo(let place, let id, let size): return try await fetchPhoto(place, id, size)
                case .tile(let tile):
                    guard let url = tile.url(template) else { throw Problem.map }
                    let (data, status) = try await fetchTile(url)
                    if status == 404 || status == 204 { return Data() } // rien à cet endroit
                    guard status == 200 else { throw Problem.map }
                    return try OfflineStore.pack(data)
                }
            } catch {
                try Task.checkCancellation()
                guard attempt < Self.attempts else { throw item.isTile ? Problem.map : error }
                try await Task.sleep(for: retryDelay * attempt)
            }
        }
        throw Problem.incomplete
    }
}
