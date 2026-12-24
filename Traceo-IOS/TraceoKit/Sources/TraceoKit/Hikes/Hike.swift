import Foundation

/// Randonnée complète, telle que l'API l'ouvre.
public struct Hike: Decodable, Identifiable, Equatable, Sendable {
    /// Morceau de trace entre deux points de passage.
    public struct Segment: Decodable, Equatable, Sendable {
        public let mode: String
        public let points: [TrackPoint]
        /// Trajet en transport : ni distance ni dénivelé.
        public var isJump: Bool { mode == "jump" }

        private enum Keys: String, CodingKey { case mode, coordinates }
        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Keys.self)
            mode = try values.decode(String.self, forKey: .mode)
            points = try values.decodeIfPresent([TrackPoint].self, forKey: .coordinates) ?? []
        }
    }

    /// Point de passage. Un arrêt coupe la randonnée en étapes (A-41).
    public struct Waypoint: Decodable, Equatable, Sendable {
        public enum Stop: String, Decodable, Sendable { case bivouac, end }

        public let coordinate: Coordinate
        public let stop: Stop?
        public let bivouacID: String?
        /// Nom et note de l'étape qui finit ici.
        public let stageName: String
        public let stageNote: String

        private enum Keys: String, CodingKey { case lat, lon, stop, bivouac, stageName, stageNote }
        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Keys.self)
            coordinate = Coordinate(latitude: try values.decode(Double.self, forKey: .lat), longitude: try values.decode(Double.self, forKey: .lon))
            stop = try values.decodeIfPresent(Stop.self, forKey: .stop)
            bivouacID = try values.decodeIfPresent(String.self, forKey: .bivouac)
            stageName = try values.decodeIfPresent(String.self, forKey: .stageName) ?? ""
            stageNote = try values.decodeIfPresent(String.self, forKey: .stageNote) ?? ""
        }
    }

    public struct FinalStage: Decodable, Equatable, Sendable {
        public let name: String
        public let note: String
    }

    public let id: String
    public let title: String
    public let description: String
    public let isPublic: Bool
    public let publishedAt: Date?
    /// `nil` : utilisateur supprimé.
    public let author: String?
    public let isMine: Bool
    public let waypoints: [Waypoint]
    public let segments: [Segment]
    public let finalStage: FinalStage
    public let bivouacs: [Place]

    private enum Keys: String, CodingKey {
        case id, title, description, visibility, publishedAt, author, mine, waypoints, segments, finalStage, bivouacs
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
        waypoints = try values.decodeIfPresent([Waypoint].self, forKey: .waypoints) ?? []
        segments = try values.decodeIfPresent([Segment].self, forKey: .segments) ?? []
        finalStage = try values.decodeIfPresent(FinalStage.self, forKey: .finalStage) ?? FinalStage(name: "", note: "")
        bivouacs = try values.decodeIfPresent([Place].self, forKey: .bivouacs) ?? []
    }
}

/// Point de trace : [longitude, latitude] ou [longitude, latitude, altitude].
public struct TrackPoint: Decodable, Equatable, Sendable {
    public let coordinate: Coordinate
    public let elevation: Double?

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
