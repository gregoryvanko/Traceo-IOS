import Foundation

/// Randonnée gardée sur l'appareil, telle qu'une mise hors ligne l'a rapportée (C-02).
public struct OfflinePack: Codable, Identifiable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case partial, ready }

    /// Dossier du paquet : une mise à jour en remplit un nouveau, l'ancien sert jusqu'au bout.
    public let key: String
    public let hikeID: String
    public let userID: String
    public internal(set) var title: String
    public internal(set) var distance: Double
    public internal(set) var ascent: Double
    public internal(set) var status = Status.partial
    /// Version de la randonnée sur le serveur (C-06).
    var version: String
    /// Adresse des tuiles : elle contient leur date.
    let template: String
    public let withPhotos: Bool
    public internal(set) var savedAt: Date?
    var count = 0
    public internal(set) var bytes = 0
    /// Modifiée depuis sur le serveur.
    public internal(set) var isChanged = false
    /// Dépubliée ou supprimée : effacée une fois fermée.
    public internal(set) var isGone = false
    /// Points créés ou modifiés pendant le suivi.
    public internal(set) var added: [LocalPlace] = []
    /// Points supprimés pendant le suivi ; absent des copies plus anciennes.
    var removed: [String]?
    public var id: String { key }
}

/// Réponse de GET /api/hikes/:id/offline.
public struct OfflinePlan: Decodable, Sendable {
    struct Zone: Decodable { let tiles: [TileID] }
    struct Photo: Decodable { let id: String }
    struct PhotoOwner: Decodable { let photos: [Photo]? }

    public let hike: Hike
    public let places: [PlaceSheet]
    let version: String
    let tiles: [TileID]
    let distance: Double
    let ascent: Double

    private enum Keys: String, CodingKey { case hike, places, version, zone }
    private struct Figures: Decodable { let distance, ascent: Double? }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        hike = try values.decode(Hike.self, forKey: .hike)
        places = try values.decode([PlaceSheet].self, forKey: .places)
        version = try values.decode(String.self, forKey: .version)
        tiles = try values.decode(Zone.self, forKey: .zone).tiles
        let figures = try values.decode(Figures.self, forKey: .hike)
        (distance, ascent) = (figures.distance ?? 0, figures.ascent ?? 0)
    }
}

/// Tailles annoncées avant le téléchargement (C-04).
public struct OfflineSummary: Decodable, Equatable, Sendable {
    public let tileCount: Int
    public let estimatedBytes: Int
    public let photoCount: Int
    public let photoBytes: Int
    /// Au-delà d'une limite d'OpenFreeMap, l'utilisateur lance plusieurs téléchargements (C-22).
    public var downloadCount: Int { max(1, (tileCount + OfflineDownload.Limits.standard.tiles - 1) / OfflineDownload.Limits.standard.tiles) }
}

/// État d'une randonnée gardée, vu par le serveur. Seul `isAvailable == false` efface une copie.
public struct OfflineStatus: Decodable, Equatable, Sendable {
    public let id: String
    public let isAvailable: Bool
    public let version: String?
    private enum CodingKeys: String, CodingKey { case id, isAvailable = "available", version }
}

extension TileID: Decodable {
    /// [zoom, x, y].
    public init(from decoder: any Decoder) throws {
        var values = try decoder.unkeyedContainer()
        self.init(z: try values.decode(Int.self), x: try values.decode(Int.self), y: try values.decode(Int.self))
    }
}

/// Paquets rangés dans des dossiers : « pack.json », « plan.json » (la réponse du serveur) et « files/ ».
public struct OfflineStore: Sendable {
    let root: URL

    public init(root: URL) { self.root = root }

    /// Dans le dossier de l'app, que le système ne vide pas ; hors des sauvegardes, car tout se retélécharge.
    public static func standard() -> OfflineStore {
        var root = URL.applicationSupportDirectory.appending(path: "Offline", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        return OfflineStore(root: root)
    }

    static func tileName(_ tile: TileID) -> String { "t-\(tile.z)-\(tile.x)-\(tile.y)" }
    static func photoName(_ id: String, _ size: PlacePhoto.Size) -> String { "p-\(id)-\(size.rawValue)" }

    private func folder(_ key: String) -> URL { root.appending(path: key, directoryHint: .isDirectory) }
    private func files(_ key: String) -> URL { folder(key).appending(path: "files", directoryHint: .isDirectory) }

    /// Contrôle (C-19) : une randonnée dont un fichier manque n'est plus « prête ».
    public func packs() -> [OfflinePack] {
        let keys = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return keys.compactMap { key in
            guard let data = try? Data(contentsOf: folder(key).appending(path: "pack.json")), var pack = try? JSONDecoder().decode(OfflinePack.self, from: data) else { return nil }
            let found = measure(key)
            let isComplete = found.count == pack.count && found.bytes == pack.bytes && FileManager.default.fileExists(atPath: folder(key).appending(path: "plan.json").path)
            if pack.status == .ready, !isComplete {
                pack.status = .partial
                try? save(pack)
            }
            pack.bytes = found.bytes
            return pack
        }
    }

    func save(_ pack: OfflinePack) throws {
        try FileManager.default.createDirectory(at: files(pack.key), withIntermediateDirectories: true)
        try JSONEncoder().encode(pack).write(to: folder(pack.key).appending(path: "pack.json"), options: .atomic)
    }

    func save(plan: Data, _ key: String) throws { try plan.write(to: folder(key).appending(path: "plan.json"), options: .atomic) }

    /// La randonnée et ses fiches, relues.
    public func plan(_ pack: OfflinePack) -> OfflinePlan? {
        (try? Data(contentsOf: folder(pack.key).appending(path: "plan.json"))).flatMap { try? JSONDecoder().decode(OfflinePlan.self, from: $0) }
    }

    /// Copie relue, puis changée : un téléchargement a pu la toucher entre-temps.
    private func change(_ key: String, _ change: (inout OfflinePack) -> Void) {
        guard let data = try? Data(contentsOf: folder(key).appending(path: "pack.json")), let former = try? JSONDecoder().decode(OfflinePack.self, from: data) else { return }
        var pack = former
        change(&pack)
        if pack != former { try? save(pack) }
    }

    /// C-06 : modifiée, ou plus lisible.
    public func mark(_ pack: OfflinePack, _ status: OfflineStatus) {
        change(pack.key) { ($0.isGone, $0.isChanged) = (!status.isAvailable, status.isAvailable && status.version != $0.version) }
    }

    /// Point créé ou modifié pendant le suivi : la copie le garde, pour qu'il reste sur la carte si le réseau se perd de nouveau.
    public func add(_ sheet: PlaceSheet, to pack: OfflinePack) {
        let place = LocalPlace(sheet, creatorID: pack.userID)
        change(pack.key) { $0.added = $0.added.filter { $0.id != place.id } + [place] }
    }

    /// Point supprimé pendant le suivi : il ne doit pas revenir sans réseau.
    public func remove(place id: String, from pack: OfflinePack) {
        change(pack.key) {
            $0.added.removeAll { $0.id == id }
            $0.removed = ($0.removed ?? []).filter { $0 != id } + [id]
        }
    }

    /// Bivouacs et POI gardés avec la randonnée, en lecture, tels que laissés pendant le suivi.
    public func places(_ pack: OfflinePack, _ plan: OfflinePlan) -> [PlaceSheet] {
        let known = Set(plan.places.map(\.place.id)), removed = Set(pack.removed ?? [])
        let kept = plan.places.filter { !removed.contains($0.place.id) }.map { sheet in
            pack.added.first { $0.id == sheet.place.id }.map(sheet.with) ?? sheet
        }
        return kept + pack.added.filter { !known.contains($0.id) }.map { PlaceSheet($0) }
    }

    public func delete(_ key: String) { try? FileManager.default.removeItem(at: folder(key)) }
    public func deleteAll() {
        for key in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] { delete(key) }
    }

    // MARK: Fichiers

    func names(_ key: String) -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: files(key).path)) ?? []) }
    func write(_ data: Data, _ name: String, _ key: String) throws { try data.write(to: files(key).appending(path: name), options: .atomic) }
    func read(_ name: String, _ key: String) -> Data? { try? Data(contentsOf: files(key).appending(path: name)) }
    func remove(_ name: String, _ key: String) { try? FileManager.default.removeItem(at: files(key).appending(path: name)) }

    func measure(_ key: String) -> (count: Int, bytes: Int) {
        let found = (try? FileManager.default.contentsOfDirectory(at: files(key), includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return (found.count, found.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) })
    }

    /// Tuile gardée par une randonnée ou une autre ; vide si la source n'avait rien à cet endroit.
    public func tile(_ tile: TileID) -> Data? { first(Self.tileName(tile)).flatMap { $0.isEmpty ? $0 : Self.unpack($0) } }
    public func photo(_ id: String, _ size: PlacePhoto.Size) -> Data? { first(Self.photoName(id, size)) }

    private func first(_ name: String) -> Data? {
        for key in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
            if let data = read(name, key) { return data }
        }
        return nil
    }

    /// Les tuiles arrivent décompressées : recompressées, elles prennent deux fois moins de place.
    static func pack(_ data: Data) throws -> Data { data.isEmpty ? data : try (data as NSData).compressed(using: .zlib) as Data }
    static func unpack(_ data: Data) -> Data? { try? (data as NSData).decompressed(using: .zlib) as Data }
}
