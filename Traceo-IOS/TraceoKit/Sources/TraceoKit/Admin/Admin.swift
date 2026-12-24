import Foundation

/// Auteur ou créateur ; `login` est `nil` pour un utilisateur supprimé.
public struct ContentOwner: Decodable, Equatable, Sendable {
    public let id: String
    public let login: String?
}

/// ADM-03. L'adresse e-mail n'est jamais donnée à l'administrateur.
public struct AdminUser: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let login: String
    public let isAdmin: Bool
    public let createdAt: Date?
    /// Dernière connexion, ou dernière utilisation d'une connexion.
    public let lastSeenAt: Date?
    public let hikes: Int
    public let bivouacs: Int
    public let pois: Int

    private enum Keys: String, CodingKey { case id, login, role, createdAt, lastSeenAt, hikes, bivouacs, pois }
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        id = try values.decode(String.self, forKey: .id)
        login = try values.decode(String.self, forKey: .login)
        isAdmin = try values.decodeIfPresent(String.self, forKey: .role) == "admin"
        createdAt = try values.decodeIfPresent(String.self, forKey: .createdAt).flatMap(Date.init(api:))
        lastSeenAt = try values.decodeIfPresent(String.self, forKey: .lastSeenAt).flatMap(Date.init(api:))
        hikes = try values.decodeIfPresent(Int.self, forKey: .hikes) ?? 0
        bivouacs = try values.decodeIfPresent(Int.self, forKey: .bivouacs) ?? 0
        pois = try values.decodeIfPresent(Int.self, forKey: .pois) ?? 0
    }
}

/// Randonnée de la liste globale (ADM-09).
public struct AdminHike: Decodable, Identifiable, Equatable, Sendable {
    public let hike: HikeSummary
    public let owner: ContentOwner
    public var id: String { hike.id }

    private enum Keys: String, CodingKey { case owner }
    public init(from decoder: any Decoder) throws {
        hike = try HikeSummary(from: decoder)
        owner = try decoder.container(keyedBy: Keys.self).decode(ContentOwner.self, forKey: .owner)
    }
}

/// Bivouac ou POI de la liste globale.
public struct AdminPlace: Decodable, Identifiable, Equatable, Sendable {
    public let place: Place
    /// Randonnées, de tous, qui utilisent ce bivouac ; `nil` pour un POI.
    public let hikeCount: Int?
    public var id: String { place.id }
    public var updatedAt: Date? { Date(api: place.updatedAt) }

    private enum Keys: String, CodingKey { case hikes }
    public init(from decoder: any Decoder) throws {
        place = try Place(from: decoder)
        hikeCount = try decoder.container(keyedBy: Keys.self).decodeIfPresent(Int.self, forKey: .hikes)
    }
}

/// Avis de la liste globale (ADM-15).
public struct AdminReview: Decodable, Identifiable, Equatable, Sendable {
    public let review: Review
    /// Titre de la randonnée ou nom du bivouac.
    public let title: String
    public let target: ReviewTarget
    /// Sa randonnée est redevenue privée.
    public let isHidden: Bool
    public var id: String { review.id }

    private enum Keys: String, CodingKey { case target }
    private struct Target: Decodable { let kind, id: String; let title, visibility: String? }
    public init(from decoder: any Decoder) throws {
        review = try Review(from: decoder)
        let target = try decoder.container(keyedBy: Keys.self).decode(Target.self, forKey: .target)
        title = target.title ?? ""
        self.target = target.kind == "hike" ? .hike(target.id) : .bivouac(target.id)
        isHidden = target.kind == "hike" && target.visibility != "public"
    }
}

/// Demande d'un utilisateur sur un point communautaire (COM-05).
public struct AdminRequest: Decodable, Identifiable, Equatable, Sendable {
    public enum Change: Equatable, Sendable {
        case edit(from: PlaceFields, to: PlaceFields), move(to: Coordinate), delete, photo(String)
    }
    public let id: String
    public let place: Place
    public let change: Change
    public let comment: String
    public let createdAt: Date?
    public let requester: ContentOwner

    private enum Keys: String, CodingKey { case id, kind, place, photo, lat, lon, changes, current, comment, createdAt, requester }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        id = try values.decode(String.self, forKey: .id)
        place = try values.decode(Place.self, forKey: .place)
        comment = try values.decodeIfPresent(String.self, forKey: .comment) ?? ""
        createdAt = try values.decodeIfPresent(String.self, forKey: .createdAt).flatMap(Date.init(api:))
        requester = try values.decode(ContentOwner.self, forKey: .requester)
        switch try values.decode(PlaceRequest.Kind.self, forKey: .kind) {
        case .edit:
            let current = try values.decode(PlaceSheet.self, forKey: .current).fields
            change = .edit(from: current, to: try values.decode(ProposedFields.self, forKey: .changes).applied(to: current))
        case .move:
            change = .move(to: Coordinate(latitude: try values.decode(Double.self, forKey: .lat), longitude: try values.decode(Double.self, forKey: .lon)))
        case .delete: change = .delete
        case .photo: change = .photo(try values.decode(String.self, forKey: .photo))
        }
    }
}

/// Champs proposés : seuls ceux qui changent sont présents ; `null` efface un nombre.
private struct ProposedFields: Decodable {
    private enum Keys: String, CodingKey { case name, type, description, remarks, elevation, attributes }
    private enum Attribute: String, CodingKey { case water, shelter, flat, tentCapacity }
    private let edits: [@Sendable (inout PlaceFields) -> Void]

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        var edits: [@Sendable (inout PlaceFields) -> Void] = []
        if let name = try values.decodeIfPresent(String.self, forKey: .name) { edits.append { $0.name = name } }
        if let kind = try values.decodeIfPresent(Place.Kind.self, forKey: .type) { edits.append { $0.kind = kind } }
        if let text = try values.decodeIfPresent(String.self, forKey: .description) { edits.append { $0.description = text } }
        if let text = try values.decodeIfPresent(String.self, forKey: .remarks) { edits.append { $0.remarks = text } }
        if values.contains(.elevation) {
            let meters = try values.decodeIfPresent(Double.self, forKey: .elevation).map { Int($0.rounded()) }
            edits.append { $0.elevation = meters }
        }
        if values.contains(.attributes) {
            let attributes = try values.nestedContainer(keyedBy: Attribute.self, forKey: .attributes)
            if let answer = try attributes.decodeIfPresent(PlaceFields.Answer.self, forKey: .water) { edits.append { $0.water = answer } }
            if let answer = try attributes.decodeIfPresent(PlaceFields.Answer.self, forKey: .shelter) { edits.append { $0.shelter = answer } }
            if let answer = try attributes.decodeIfPresent(PlaceFields.Answer.self, forKey: .flat) { edits.append { $0.flat = answer } }
            if attributes.contains(.tentCapacity) {
                let tents = try attributes.decodeIfPresent(Int.self, forKey: .tentCapacity)
                edits.append { $0.tents = tents }
            }
        }
        self.edits = edits
    }

    func applied(to fields: PlaceFields) -> PlaceFields { edits.reduce(into: fields) { $1(&$0) } }
}

/// Paramètres généraux (ADM-16).
public struct AppSettings: Decodable, Equatable, Sendable {
    public enum Key: String, Sendable { case placeDelayHours, logRetentionDays }
    public struct Values: Decodable, Equatable, Sendable { public let placeDelayHours, logRetentionDays: Int }
    public struct Limits: Decodable, Equatable, Sendable {
        public struct Limit: Decodable, Equatable, Sendable { public let min, max: Int }
        public let placeDelayHours, logRetentionDays: Limit
    }
    public let settings: Values
    public let defaults: Values
    public let limits: Limits
}

/// Calcul d'itinéraire (ADM-13), valable pour tous dès le calcul suivant.
public struct RoutingSettings: Codable, Equatable, Sendable {
    public static let preferences = 0.1...2.0
    public static let difficulties = 0...6

    public var hikingRoutesPreference: Double
    public var difficultyLimit: Int
    public var preferredDifficulty: Int
    public var avoidsClimbs, isQuiet, followsRivers, followsForests, avoidsTowns, avoidsMud, allowsSteps, allowsFerries: Bool

    /// Le serveur refuse une difficulté préférée au-delà de la maximale.
    public var isValid: Bool { preferredDifficulty <= difficultyLimit }

    private enum CodingKeys: String, CodingKey {
        case hikingRoutesPreference = "hiking_routes_preference", difficultyLimit = "SAC_scale_limit", preferredDifficulty = "SAC_scale_preferred"
        case avoidsClimbs = "consider_elevation", isQuiet = "consider_noise", followsRivers = "consider_river", followsForests = "consider_forest"
        case avoidsTowns = "consider_town", avoidsMud = "iswet", allowsSteps = "allow_steps", allowsFerries = "allow_ferries"
    }
}

/// Une ligne du journal (ADM-05).
public struct LogEntry: Decodable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Decodable, CaseIterable, Sendable { case request, activity, error }
    public let id: String
    public let kind: Kind
    public let date: Date?
    /// `nil` : visiteur ou système.
    public let user: ContentOwner?
    public let ip: String?
    public let summary: String
    /// Tous les champs enregistrés, en JSON lisible.
    public let detail: String

    public init(from decoder: any Decoder) throws {
        guard case .object(var fields) = try AnyJSON(from: decoder) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "objet attendu"))
        }
        let values = try decoder.container(keyedBy: Keys.self)
        id = try values.decode(String.self, forKey: .id)
        kind = try values.decode(Kind.self, forKey: .type)
        date = try values.decodeIfPresent(String.self, forKey: .date).flatMap(Date.init(api:))
        user = try values.decodeIfPresent(ContentOwner.self, forKey: .user)
        // Une adresse IPv4 reçue par une prise IPv6.
        ip = fields["ip"]?.text.map { $0.lowercased().hasPrefix("::ffff:") && $0.contains(".") ? String($0.dropFirst(7)) : $0 }
        func text(_ key: String) -> String? { fields[key]?.text }
        switch kind {
        case .request:
            summary = "\(text("method") ?? "") \(text("url") ?? "") → \(text("status") ?? "?") · \(text("durationMs") ?? "?") ms"
        case .error:
            let place = text("url").map { " (\(text("method") ?? "") \($0))" } ?? ""
            summary = "\(text("errorName") ?? "Error") : \(text("message") ?? "")\(place)"
        case .activity:
            var object: String?
            if case .object(let details) = fields["details"] { object = details["object"]?.text }
            summary = [text("action"), object].compactMap(\.self).joined(separator: " · ")
        }
        fields["id"] = nil
        fields["user"] = user.map { .string($0.login ?? $0.id) } ?? .null
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        detail = String(decoding: try encoder.encode(AnyJSON.object(fields)), as: UTF8.self)
    }

    private enum Keys: String, CodingKey { case id, type, date, user }
}

/// Valeur JSON de forme inconnue.
private enum AnyJSON: Codable {
    case string(String), integer(Int), number(Double), flag(Bool), list([AnyJSON]), object([String: AnyJSON]), null

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let flag = try? value.decode(Bool.self) { self = .flag(flag) }
        else if let integer = try? value.decode(Int.self) { self = .integer(integer) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let string = try? value.decode(String.self) { self = .string(string) }
        else if let list = try? value.decode([AnyJSON].self) { self = .list(list) }
        else { self = .object(try value.decode([String: AnyJSON].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .string(let string): try value.encode(string)
        case .integer(let integer): try value.encode(integer)
        case .number(let number): try value.encode(number)
        case .flag(let flag): try value.encode(flag)
        case .list(let list): try value.encode(list)
        case .object(let object): try value.encode(object)
        case .null: try value.encodeNil()
        }
    }

    var text: String? {
        switch self {
        case .string(let string): string
        case .integer(let integer): String(integer)
        case .number(let number): String(number)
        default: nil
        }
    }
}

/// Filtres du journal (ADM-06).
public struct LogFilter: Hashable, Sendable {
    public enum Author: Hashable, Sendable { case all, nobody, login(String) }
    public var kind: LogEntry.Kind?
    public var author = Author.all
    /// Tout ou partie d'une adresse.
    public var ip = ""
    /// Jours entiers, dans le fuseau de l'appareil.
    public var from: Date?
    public var to: Date?

    public init(author: Author = .all) { self.author = author }
    public var isEmpty: Bool { self == LogFilter() }

    func parameters(calendar: Calendar = .current) -> [String: String] {
        var result: [String: String] = [:]
        if let kind { result["type"] = kind.rawValue }
        switch author {
        case .all: break
        case .nobody: result["user"] = "-"
        case .login(let login): result["user"] = login
        }
        let ip = ip.trimmingCharacters(in: .whitespaces)
        if !ip.isEmpty { result["ip"] = ip }
        if let from { result["from"] = calendar.startOfDay(for: from).ISO8601Format() }
        if let to, let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: to)) { result["to"] = next.ISO8601Format() }
        return result
    }
}

public struct LogPage: Decodable, Sendable {
    public let logs: [LogEntry]
    /// À redonner pour lire la suite ; `nil` à la fin.
    public let next: String?
}

/// Administration : le serveur refuse ces appels à tout autre compte.
extension APIClient {
    public func adminUsers() async throws -> AreaContent<AdminUser> {
        struct Answer: Decodable { let users: [AdminUser] }
        return AreaContent(items: try await (call("GET", "admin/users") as Answer).users, isTruncated: false)
    }
    public func adminSummary(of user: String) async throws -> AccountSummary { try await call("GET", "admin/users/\(user)/summary") }
    public func adminFootprint(of user: String) async throws -> AccountFootprint { try await call("GET", "admin/users/\(user)/footprint") }
    public func adminDelete(user: String) async throws { try await send("DELETE", "admin/users/\(user)", timeout: 60) }

    public func adminHikes() async throws -> AreaContent<AdminHike> {
        struct Answer: Decodable { let hikes: [AdminHike]; let truncated: Bool }
        let answer: Answer = try await call("GET", "admin/hikes", timeout: 30)
        return AreaContent(items: answer.hikes, isTruncated: answer.truncated)
    }
    public func adminPlaces() async throws -> AreaContent<AdminPlace> {
        struct Answer: Decodable { let places: [AdminPlace]; let truncated: Bool }
        let answer: Answer = try await call("GET", "admin/places", timeout: 30)
        return AreaContent(items: answer.places, isTruncated: answer.truncated)
    }
    public func adminReviews() async throws -> AreaContent<AdminReview> {
        struct Answer: Decodable { let reviews: [AdminReview]; let truncated: Bool }
        let answer: Answer = try await call("GET", "admin/reviews", timeout: 30)
        return AreaContent(items: answer.reviews, isTruncated: answer.truncated)
    }

    /// Les plus anciennes d'abord.
    public func adminRequests() async throws -> [AdminRequest] {
        struct Answer: Decodable { let requests: [AdminRequest] }
        return try await (call("GET", "admin/requests") as Answer).requests
    }
    /// `accept` : le changement est fait aussitôt ; sinon la demande est effacée sans rien changer.
    public func answerRequest(_ id: String, accept: Bool) async throws {
        try await send("POST", "admin/requests/\(id)/\(accept ? "accept" : "refuse")", timeout: 30)
    }

    public func adminLogs(_ filter: LogFilter, before cursor: String? = nil) async throws -> LogPage {
        var query = filter.parameters()
        if let cursor { query["before"] = cursor }
        return try await call("GET", "admin/logs", query: query, timeout: 30)
    }

    public func appSettings() async throws -> AppSettings { try await call("GET", "admin/settings") }
    public func setAppSetting(_ key: AppSettings.Key, to value: Int) async throws -> AppSettings {
        try await call("PUT", "admin/settings", body: [key.rawValue: value], timeout: 60)
    }

    private struct Routing: Decodable { let settings, defaults: RoutingSettings }
    public func routingSettings() async throws -> (settings: RoutingSettings, defaults: RoutingSettings) {
        let answer: Routing = try await call("GET", "admin/routing-settings")
        return (answer.settings, answer.defaults)
    }
    public func setRoutingSettings(_ settings: RoutingSettings) async throws -> RoutingSettings {
        try await (call("PUT", "admin/routing-settings", body: settings) as Routing).settings
    }
}
