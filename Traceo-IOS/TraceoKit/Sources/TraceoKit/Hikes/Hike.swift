import Foundation

/// Randonnée complète, telle que l'API l'ouvre.
public struct Hike: Decodable, Identifiable, Equatable, Sendable {
    /// Morceau de trace entre deux points de passage.
    public struct Segment: Codable, Equatable, Sendable {
        /// Sur les sentiers (A-12), en ligne droite (A-13), ou saut : trajet en transport, sans distance ni dénivelé.
        public enum Mode: String, Codable, CaseIterable, Sendable { case routed, free, jump }
        public enum Status: String, Codable, Sendable {
            case computed
            /// Routé, en ligne droite en attendant son calcul (T-09).
            case pending
            /// Aucun chemin trouvé (A-21).
            case notFound = "not_found"
        }

        public let mode: Mode
        public let status: Status
        public let points: [TrackPoint]
        public var isJump: Bool { mode == .jump }

        private enum Keys: String, CodingKey { case mode, status, coordinates }

        init(_ mode: Mode, _ status: Status, _ points: [TrackPoint]) {
            (self.mode, self.status, self.points) = (mode, status, points)
        }

        static func straight(_ from: Coordinate, _ to: Coordinate, _ mode: Mode) -> Segment {
            Segment(mode, mode == .routed ? .pending : .computed, [TrackPoint(from), TrackPoint(to)])
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Keys.self)
            mode = try values.decode(Mode.self, forKey: .mode)
            status = try values.decodeIfPresent(Status.self, forKey: .status) ?? .computed
            points = try values.decodeIfPresent([TrackPoint].self, forKey: .coordinates) ?? []
        }

        public func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: Keys.self)
            try values.encode(mode, forKey: .mode)
            try values.encode(status, forKey: .status)
            try values.encode(points, forKey: .coordinates)
        }
    }

    /// Point de passage. Un arrêt coupe la randonnée en étapes (A-41).
    public struct Waypoint: Codable, Equatable, Sendable {
        public enum Stop: String, Codable, Sendable { case bivouac, end }

        public internal(set) var coordinate: Coordinate
        public internal(set) var stop: Stop?
        public internal(set) var bivouacID: String?
        /// Nom et note de l'étape qui finit ici.
        var stageText = FinalStage.empty
        public var stageName: String { stageText.name }
        public var stageNote: String { stageText.note }

        private enum Keys: String, CodingKey { case lat, lon, stop, bivouac, stageName, stageNote }

        init(_ coordinate: Coordinate, stop: Stop? = nil, bivouacID: String? = nil) {
            (self.coordinate, self.stop, self.bivouacID) = (coordinate, stop, bivouacID)
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Keys.self)
            coordinate = Coordinate(latitude: try values.decode(Double.self, forKey: .lat), longitude: try values.decode(Double.self, forKey: .lon))
            stop = try values.decodeIfPresent(Stop.self, forKey: .stop)
            bivouacID = try values.decodeIfPresent(String.self, forKey: .bivouac)
            stageText = FinalStage(
                name: try values.decodeIfPresent(String.self, forKey: .stageName) ?? "",
                note: try values.decodeIfPresent(String.self, forKey: .stageNote) ?? ""
            )
        }

        public func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: Keys.self)
            try values.encode(coordinate.latitude, forKey: .lat)
            try values.encode(coordinate.longitude, forKey: .lon)
            try values.encode(stop, forKey: .stop)
            if stop == .bivouac { try values.encodeIfPresent(bivouacID, forKey: .bivouac) }
            try values.encode(stageName, forKey: .stageName)
            try values.encode(stageNote, forKey: .stageNote)
        }
    }

    public struct FinalStage: Codable, Equatable, Sendable {
        public let name: String
        public let note: String
        public init(name: String, note: String) { (self.name, self.note) = (name, note) }
        static let empty = FinalStage(name: "", note: "")
    }

    public let id: String
    public private(set) var title: String
    public private(set) var description: String
    public private(set) var isPublic: Bool
    public private(set) var publishedAt: Date?
    /// `nil` : utilisateur supprimé.
    public let author: String?
    public let isMine: Bool
    /// La mienne, ou n'importe laquelle pour l'administrateur.
    public let canEdit: Bool
    public private(set) var waypoints: [Waypoint]
    public private(set) var segments: [Segment]
    public private(set) var finalStage: FinalStage
    public private(set) var bivouacs: [Place]

    func with(_ track: Track, bivouacs: [Place]) -> Hike {
        var hike = self
        (hike.waypoints, hike.segments, hike.finalStage) = (track.waypoints, track.segments, track.finalStage)
        let used = Set(track.waypoints.compactMap(\.bivouacID))
        hike.bivouacs = bivouacs.filter { used.contains($0.id) }
        return hike
    }

    func with(details other: Hike) -> Hike {
        var hike = self
        (hike.title, hike.description, hike.isPublic, hike.publishedAt) = (other.title, other.description, other.isPublic, other.publishedAt)
        return hike
    }

    private enum Keys: String, CodingKey {
        case id, title, description, visibility, publishedAt, author, mine, canEdit, waypoints, segments, finalStage, bivouacs
    }
    private struct Author: Decodable { let login: String? }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        description = try values.decodeIfPresent(String.self, forKey: .description) ?? ""
        isPublic = try values.decodeIfPresent(String.self, forKey: .visibility) == "public"
        publishedAt = try values.decodeIfPresent(String.self, forKey: .publishedAt).flatMap(Date.init(api:))
        author = try values.decodeIfPresent(Author.self, forKey: .author)?.login
        isMine = try values.decodeIfPresent(Bool.self, forKey: .mine) ?? false
        canEdit = try values.decodeIfPresent(Bool.self, forKey: .canEdit) ?? false
        waypoints = try values.decodeIfPresent([Waypoint].self, forKey: .waypoints) ?? []
        segments = try values.decodeIfPresent([Segment].self, forKey: .segments) ?? []
        finalStage = try values.decodeIfPresent(FinalStage.self, forKey: .finalStage) ?? .empty
        bivouacs = try values.decodeIfPresent([Place].self, forKey: .bivouacs) ?? []
    }
}

/// Point de trace : [longitude, latitude] ou [longitude, latitude, altitude].
public struct TrackPoint: Codable, Equatable, Sendable {
    public let coordinate: Coordinate
    public let elevation: Double?

    public init(_ coordinate: Coordinate, elevation: Double? = nil) { (self.coordinate, self.elevation) = (coordinate, elevation) }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.unkeyedContainer()
        try values.encode(coordinate.longitude)
        try values.encode(coordinate.latitude)
        if let elevation { try values.encode(elevation) }
    }

    public init(from decoder: any Decoder) throws {
        var values = try decoder.unkeyedContainer()
        let longitude = try values.decode(Double.self)
        coordinate = Coordinate(latitude: try values.decode(Double.self), longitude: longitude)
        elevation = try values.decodeIfPresent(Double.self)
    }
}

/// Randonnée ouverte, avec ce qui se calcule une seule fois : profil et étapes.
public final class OpenedHike: Sendable {
    public let hike: Hike
    public let profile: ElevationProfile
    public let stages: [Stage]
    /// Statistiques de toute la trace.
    public let stats: TrackStats

    public init(_ hike: Hike) {
        self.hike = hike
        profile = ElevationProfile(hike.segments)
        stages = Stage.list(of: hike, profile: profile)
        stats = profile.stats()
    }
}

/// Ligne de « Mes randonnées » (A-70).
public struct HikeSummary: Decodable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let isPublic: Bool
    /// En mètres.
    public let distance: Double
    public let ascent: Double
    /// 0 : encore sans trace.
    public let stageCount: Int
    public let updatedAt: Date?
    /// Auteur d'un favori ; `nil` : utilisateur supprimé.
    public let author: String?

    private enum Keys: String, CodingKey { case id, title, visibility, distance, ascent, stageCount, updatedAt, author }
    private struct Author: Decodable { let login: String? }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        isPublic = try values.decodeIfPresent(String.self, forKey: .visibility) == "public"
        distance = try values.decodeIfPresent(Double.self, forKey: .distance) ?? 0
        ascent = try values.decodeIfPresent(Double.self, forKey: .ascent) ?? 0
        stageCount = try values.decodeIfPresent(Int.self, forKey: .stageCount) ?? 0
        updatedAt = try values.decodeIfPresent(String.self, forKey: .updatedAt).flatMap(Date.init(api:))
        author = try values.decodeIfPresent(Author.self, forKey: .author)?.login
    }
}

/// Tri de « Mes randonnées », fait par le serveur.
public enum HikeSort: String, CaseIterable, Sendable { case updated, title, distance }

/// Bivouac ou POI que j'ai créé.
public struct OwnPlace: Decodable, Identifiable, Equatable, Sendable {
    public let place: Place
    /// Nombre de mes randonnées qui utilisent ce bivouac.
    public let hikeCount: Int
    public var id: String { place.id }
    public var updatedAt: Date? { Date(api: place.updatedAt) }

    private enum Keys: String, CodingKey { case hikes }
    public init(from decoder: any Decoder) throws {
        place = try Place(from: decoder)
        hikeCount = try decoder.container(keyedBy: Keys.self).decodeIfPresent(Int.self, forKey: .hikes) ?? 0
    }
}

/// Contenu d'un autre, gardé en favori (B-41).
public enum FavoriteItem: Decodable, Identifiable, Equatable, Sendable {
    case hike(HikeSummary)
    case place(Place)

    public var id: String {
        switch self {
        case .hike(let hike): "h\(hike.id)"
        case .place(let place): "p\(place.id)"
        }
    }

    private enum Keys: String, CodingKey { case kind, author }
    private struct Author: Decodable { let login: String? }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        if try values.decode(String.self, forKey: .kind) == "hike" {
            self = .hike(try HikeSummary(from: decoder))
        } else {
            let author = try values.decodeIfPresent(Author.self, forKey: .author)?.login
            self = .place(try Place(from: decoder).created(by: author))
        }
    }
}

public enum GPXFormat: String, CaseIterable, Sendable { case tracks, segments, files }

/// Fichier donné par le serveur.
public struct DownloadedFile: Equatable, Sendable {
    public let name: String
    public let data: Data
}

extension Date {
    /// Date de l'API : 2026-12-24T10:00:00.000Z.
    init?(api text: String) {
        guard let date = try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) else { return nil }
        self = date
    }
}
