import Foundation

/// Randonnée publique, bivouac ou POI communautaire : résultat de recherche, contenu d'un profil, favori.
public enum PublicItem: Decodable, Identifiable, Equatable, Sendable {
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

    /// Forme des favoris, qui les mélange et donne leur créateur à part.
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

public enum PublicKind: String, CaseIterable, Sendable { case hikes, places }

/// Une page de résultats, tous de la même sorte.
public struct PublicPage: Decodable, Equatable, Sendable {
    public let items: [PublicItem]
    public let hasMore: Bool

    private enum Keys: String, CodingKey { case hikes, places, more }
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        if let hikes = try values.decodeIfPresent([HikeSummary].self, forKey: .hikes) {
            items = hikes.map { .hike($0) }
        } else {
            items = try values.decode([Place].self, forKey: .places).map { .place($0) }
        }
        hasMore = try values.decode(Bool.self, forKey: .more)
    }
}

/// Ce que l'on cherche dans le contenu public (B-10, B-11).
public struct SearchCriteria: Equatable, Sendable {
    public static let textLimit = 200
    public var kind = PublicKind.hikes
    public var text = ""
    public var ranges = HikeRanges()
    public var withBivouac = false
    public var minRating: Double?
    /// `nil` : toutes les sortes de points.
    public var placeKind: Place.Kind?

    public init() {}

    /// Filtres propres aux randonnées.
    public var hasHikeFilters: Bool { withBivouac || minRating != nil || !ranges.isEmpty }
    public mutating func clearHikeFilters() { (ranges, withBivouac, minRating) = (HikeRanges(), false, nil) }

    /// `area` : zone de la carte à laquelle se limiter.
    public func parameters(in area: BoundingBox?) throws(HikeRanges.Problem) -> [String: String] {
        var result = kind == .hikes ? try ranges.parameters() : [:]
        result["kind"] = kind.rawValue
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.textLimit))
        if !text.isEmpty { result["q"] = text }
        if let area { result["bbox"] = area.parameter }
        switch kind {
        case .hikes:
            if withBivouac { result["bivouacs"] = "1" }
            if let minRating { result["rating"] = minRating.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US_POSIX"))) }
        case .places: if let placeKind { result["types"] = placeKind.rawValue }
        }
        return result
    }
}

/// Profil public (B-40) : la même chose pour tout le monde, son titulaire compris.
public struct UserProfile: Decodable, Equatable, Sendable {
    public let id: String
    public let login: String
    /// Mois d'inscription, « AAAA-MM ».
    public let since: String
    public let hikes: Int
    public let places: Int
}

/// Lien de partage (B-27), lisible sans compte.
public enum SharedItem: Equatable, Sendable {
    case hike(String), place(Place)
    var fragment: String {
        switch self {
        case .hike(let id): "hike=\(id)"
        case .place(let place): "\(place.kind == .bivouac ? "bivouac" : "poi")=\(place.id)"
        }
    }
}

extension ServerAddress {
    public func link(to item: SharedItem) -> URL { URL(string: "\(url.absoluteString)/#\(item.fragment)")! }
}
