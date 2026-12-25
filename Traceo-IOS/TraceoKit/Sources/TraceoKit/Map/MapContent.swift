import Foundation

/// Randonnée de la zone visible : sa trace simplifiée, ou son seul départ sous le zoom 12 (A-08).
public struct MapHike: Decodable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// `nil` : utilisateur supprimé.
    public let author: String?
    public let isMine: Bool
    /// En mètres.
    public let distance: Double
    public let ascent: Double
    public let stageCount: Int
    /// Vide quand seul le départ a été demandé.
    public let line: [Coordinate]
    public let start: Coordinate

    /// À partir de ce zoom, les traces remplacent les icônes de départ.
    public static let tracesMinZoom = 12.0
    /// Départ et arrivée plus proches que cette distance : une seule pastille.
    public static let samePlaceMeters = 50.0

    public var finish: Coordinate? { line.last }
    public var isLoop: Bool { finish.map { start.distance(to: $0) < Self.samePlaceMeters } ?? false }

    private enum Keys: String, CodingKey { case id, title, author, mine, distance, ascent, stageCount, line, point }
    private struct Author: Decodable { let login: String? }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        author = try values.decodeIfPresent(Author.self, forKey: .author)?.login
        isMine = try values.decode(Bool.self, forKey: .mine)
        distance = try values.decodeIfPresent(Double.self, forKey: .distance) ?? 0
        ascent = try values.decodeIfPresent(Double.self, forKey: .ascent) ?? 0
        stageCount = try values.decodeIfPresent(Int.self, forKey: .stageCount) ?? 0
        line = try values.decodeIfPresent([Coordinate].self, forKey: .line) ?? []
        guard let start = try line.first ?? values.decodeIfPresent(Coordinate.self, forKey: .point) else {
            throw DecodingError.dataCorruptedError(forKey: .point, in: values, debugDescription: "ni trace ni départ")
        }
        self.start = start
    }
}

/// Bivouac ou POI.
public struct Place: Decodable, Identifiable, Equatable, Sendable {
    /// Point qui n'est encore que sur l'appareil (C-24).
    public enum Queue: Equatable, Sendable { case waiting, refused }
    public private(set) var queue: Queue?
    /// Point du serveur dont ma modification n'est pas encore envoyée.
    public private(set) var editQueue: Queue?
    public enum Kind: String, Codable, CaseIterable, Sendable { case bivouac, water, viewpoint, danger }

    public let id: String
    public private(set) var kind: Kind
    public private(set) var name: String
    public private(set) var coordinate: Coordinate
    /// En mètres.
    public private(set) var elevation: Double?
    public let creatorID: String?
    /// `nil` : utilisateur supprimé.
    public private(set) var creator: String?
    /// Pas encore partagé avec la communauté (COM-01).
    public let isPending: Bool
    /// Je peux le renommer et le déplacer sans demande : le mien avant sa publication, ou administrateur.
    public let canMove: Bool
    /// Bivouac seulement : un POI ne reçoit pas d'avis.
    public let reviews: ReviewSummary
    /// Date ISO 8601 : l'ordre alphabétique est celui du temps.
    let updatedAt: String

    private enum Keys: String, CodingKey { case id, kind, name, lat, lon, elevation, creator, pending, canMove, reviews, updatedAt }
    private struct Creator: Decodable { let id: String?; let login: String? }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        id = try values.decode(String.self, forKey: .id)
        kind = try values.decode(Kind.self, forKey: .kind)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        coordinate = Coordinate(latitude: try values.decode(Double.self, forKey: .lat), longitude: try values.decode(Double.self, forKey: .lon))
        elevation = try values.decodeIfPresent(Double.self, forKey: .elevation)
        let author = try values.decodeIfPresent(Creator.self, forKey: .creator)
        creatorID = author?.id
        creator = author?.login
        isPending = try values.decodeIfPresent(Bool.self, forKey: .pending) ?? false
        canMove = try values.decodeIfPresent(Bool.self, forKey: .canMove) ?? isPending
        reviews = try values.decodeIfPresent(ReviewSummary.self, forKey: .reviews) ?? .none
        updatedAt = try values.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
    }

    /// Point décrit sur l'appareil.
    init(_ local: LocalPlace, queue: Queue?) {
        self.queue = queue
        (id, kind, name, coordinate) = (local.id, local.fields.kind, local.fields.name, local.coordinate)
        elevation = local.fields.elevation.map(Double.init)
        (creatorID, creator, isPending, canMove, reviews, updatedAt) = (local.creatorID, local.creator, false, queue != nil, .none, "")
    }

    /// Point d'une copie, changé depuis : le reste, dont le sablier, est gardé.
    func with(_ local: LocalPlace) -> Place {
        var place = self
        (place.kind, place.name, place.coordinate, place.elevation) = (local.fields.kind, local.fields.name, local.coordinate, local.fields.elevation.map(Double.init))
        return place
    }

    func with(_ edit: PendingEdit) -> Place {
        var place = self
        if edit.fields.kind != edit.base.kind { place.kind = edit.fields.kind }
        if edit.fields.name != edit.base.name { place.name = edit.fields.name }
        if edit.fields.elevation != edit.base.elevation { place.elevation = edit.fields.elevation.map(Double.init) }
        place.editQueue = edit.refusal == nil ? .waiting : .refused
        return place
    }

    /// Les favoris donnent leur créateur à part.
    func created(by login: String?) -> Place {
        var place = self
        place.creator = login
        return place
    }
}

/// Lieu trouvé par son nom (A-02).
public struct FoundPlace: Decodable, Equatable, Sendable {
    public let label: String
    public let coordinate: Coordinate
    /// Pour un lieu étendu : ville, région…
    public let area: BoundingBox?

    private enum Keys: String, CodingKey { case label, lat, lon, bbox }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        label = try values.decode(String.self, forKey: .label)
        coordinate = Coordinate(latitude: try values.decode(Double.self, forKey: .lat), longitude: try values.decode(Double.self, forKey: .lon))
        let box = try values.decodeIfPresent([Double].self, forKey: .bbox) ?? []
        area = box.count == 4 && box[0] != box[2] ? BoundingBox(west: box[0], south: box[1], east: box[2], north: box[3]) : nil
    }
}

/// Éléments de la zone visible ; `isTruncated` : il y en a trop, il faut zoomer.
public struct AreaContent<Item: Sendable>: Sendable {
    public let items: [Item]
    public let isTruncated: Bool
}

/// Filtres des randonnées par étapes, distance et D+ (B-17), tels qu'ils sont saisis.
public struct HikeRanges: Codable, Equatable, Sendable {
    public struct Range: Codable, Equatable, Sendable {
        public var min: Double?
        public var max: Double?
        public init(min: Double? = nil, max: Double? = nil) { self.min = min; self.max = max }
        var isEmpty: Bool { min == nil && max == nil }
    }
    public enum Problem: Error, Equatable { case invalidNumber, inverted }

    public var stages = Range()
    /// En kilomètres.
    public var distance = Range()
    /// En mètres.
    public var ascent = Range()

    public init() {}

    public var isEmpty: Bool { stages.isEmpty && distance.isEmpty && ascent.isEmpty }

    /// Paramètres de l'API : « min,max », en mètres.
    public func parameters() throws(Problem) -> [String: String] {
        var result: [String: String] = [:]
        for (name, range, factor, limit) in [("stages", stages, 1.0, 999.0), ("distance", distance, 1000, 99_999), ("ascent", ascent, 1, 999_999)] where !range.isEmpty {
            for value in [range.min, range.max] {
                if let value, !(0...limit).contains(value) { throw .invalidNumber }
            }
            if let min = range.min, let max = range.max, min > max { throw .inverted }
            result[name] = [range.min, range.max].map { $0.map { String(Int(($0 * factor).rounded())) } ?? "" }.joined(separator: ",")
        }
        return result
    }
}
