import Foundation

/// Ce que l'on saisit sur un bivouac ou un POI (A-50, A-54).
public struct PlaceFields: Codable, Equatable, Sendable {
    public enum Answer: String, Codable, CaseIterable, Sendable { case yes, no, unknown }
    /// Altitudes acceptées par le serveur, en mètres entiers.
    public static let elevations = -500...9000
    public static let tentCounts = 0...999

    public var kind: Place.Kind
    public var name = ""
    /// Bivouac seulement, comme l'eau, l'abri, le terrain plat et les tentes.
    public var description = ""
    public var water = Answer.unknown
    public var shelter = Answer.unknown
    public var flat = Answer.unknown
    public var tents: Int?
    public var remarks = ""
    /// `nil` : inconnue, ou laissée au serveur à la création.
    public var elevation: Int?

    public init(kind: Place.Kind) { self.kind = kind }

    public var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (elevation.map(Self.elevations.contains) ?? true) && (tents.map(Self.tentCounts.contains) ?? true)
    }

    /// Seulement ce qui diffère de `former` : une correction ne doit pas effacer celle d'un autre.
    func changes(from former: PlaceFields) -> [String: JSONValue] {
        var changes: [String: JSONValue] = [:]
        func add(_ key: String, _ field: KeyPath<PlaceFields, String>) {
            let text = self[keyPath: field].trimmingCharacters(in: .whitespacesAndNewlines)
            if text != former[keyPath: field] { changes[key] = .text(text) }
        }
        add("name", \.name)
        add("remarks", \.remarks)
        if elevation != former.elevation { changes["elevation"] = .number(elevation) }
        guard kind == .bivouac else {
            if kind != former.kind { changes["type"] = .text(kind.rawValue) }
            return changes
        }
        add("description", \.description)
        var attributes: [String: JSONValue] = [:]
        for (key, field) in [("water", \PlaceFields.water), ("shelter", \.shelter), ("flat", \.flat)] where self[keyPath: field] != former[keyPath: field] {
            attributes[key] = .text(self[keyPath: field].rawValue)
        }
        if tents != former.tents { attributes["tentCapacity"] = .number(tents) }
        if !attributes.isEmpty { changes["attributes"] = .object(attributes) }
        return changes
    }

    /// Mes changements par rapport à `former`, reportés sur une fiche qui a pu changer depuis.
    func applied(from former: PlaceFields, to current: PlaceFields) -> PlaceFields {
        var result = current
        func take<Value: Equatable>(_ field: WritableKeyPath<PlaceFields, Value>) {
            if self[keyPath: field] != former[keyPath: field] { result[keyPath: field] = self[keyPath: field] }
        }
        take(\.kind)
        take(\.name)
        take(\.description)
        take(\.water)
        take(\.shelter)
        take(\.flat)
        take(\.tents)
        take(\.remarks)
        take(\.elevation)
        return result
    }

    public func differs(from former: PlaceFields) -> Bool { !changes(from: former).isEmpty }
}

/// Corps d'une demande construit champ par champ ; un nombre absent s'écrit `null`.
enum JSONValue: Encodable, Equatable, Sendable {
    case text(String), number(Int?), degrees(Double), flag(Bool), object([String: JSONValue])

    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .text(let text): try value.encode(text)
        case .number(let number): if let number { try value.encode(number) } else { try value.encodeNil() }
        case .degrees(let degrees): try value.encode(degrees)
        case .flag(let flag): try value.encode(flag)
        case .object(let object): try value.encode(object)
        }
    }
}

/// Fiche complète d'un bivouac ou d'un POI, selon les droits de qui la lit.
public struct PlaceSheet: Decodable, Equatable, Sendable {
    public struct HikeName: Decodable, Identifiable, Equatable, Sendable { public let id, title: String }

    public private(set) var place: Place
    public private(set) var fields: PlaceFields
    /// Modifier, déplacer et supprimer sans demande : son créateur avant la publication, ou l'administrateur.
    public let canEdit: Bool
    /// Bivouac récent d'un autre, lu par une randonnée publique : rien à modifier ni à demander.
    public let isReadOnly: Bool
    /// Début du partage avec la communauté.
    public let communityAt: Date?
    /// Mes randonnées qui utilisent ce bivouac.
    public let hikes: [HikeName]
    /// Randonnées publiques des autres.
    public let publicHikeCount: Int
    /// Toutes celles des autres, pour qui peut supprimer.
    public let otherHikeCount: Int
    /// Dans mes favoris, à l'ouverture (B-41).
    public let isFavorite: Bool
    /// Partagé, et créé par un autre.
    public let canFavorite: Bool
    public internal(set) var photos: PlacePhotos
    public internal(set) var requests: [PlaceRequest]

    private enum Keys: String, CodingKey {
        case kind, description, attributes, remarks, canEdit, readOnly, communityAt, hikes, publicHikes, otherHikes, photos, photoLimit, requests, favorite, canFavorite
    }
    private struct Attributes: Decodable { let water, shelter, flat: PlaceFields.Answer?; let tentCapacity: Int? }

    public init(from decoder: any Decoder) throws {
        place = try Place(from: decoder)
        let values = try decoder.container(keyedBy: Keys.self)
        var fields = PlaceFields(kind: place.kind)
        fields.name = place.name
        fields.description = try values.decodeIfPresent(String.self, forKey: .description) ?? ""
        fields.remarks = try values.decodeIfPresent(String.self, forKey: .remarks) ?? ""
        fields.elevation = place.elevation.map { Int($0.rounded()) }
        if let attributes = try values.decodeIfPresent(Attributes.self, forKey: .attributes) {
            fields.water = attributes.water ?? .unknown
            fields.shelter = attributes.shelter ?? .unknown
            fields.flat = attributes.flat ?? .unknown
            fields.tents = attributes.tentCapacity
        }
        self.fields = fields
        canEdit = try values.decodeIfPresent(Bool.self, forKey: .canEdit) ?? false
        isReadOnly = try values.decodeIfPresent(Bool.self, forKey: .readOnly) ?? false
        communityAt = try values.decodeIfPresent(String.self, forKey: .communityAt).flatMap(Date.init(api:))
        hikes = try values.decodeIfPresent([HikeName].self, forKey: .hikes) ?? []
        publicHikeCount = try values.decodeIfPresent(Int.self, forKey: .publicHikes) ?? 0
        otherHikeCount = try values.decodeIfPresent(Int.self, forKey: .otherHikes) ?? 0
        isFavorite = try values.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
        canFavorite = try values.decodeIfPresent(Bool.self, forKey: .canFavorite) ?? false
        photos = PlacePhotos(photos: try values.decodeIfPresent([PlacePhoto].self, forKey: .photos) ?? [], limit: try values.decodeIfPresent(Int.self, forKey: .photoLimit) ?? 0)
        requests = try values.decodeIfPresent([PlaceRequest].self, forKey: .requests) ?? []
    }

    /// En attente d'envoi : il se modifie librement.
    public init(_ entry: PendingPlace) { self.init(entry.place, queue: entry.refusal == nil ? .waiting : .refused) }

    /// Point décrit sur l'appareil, en lecture s'il n'est pas en attente.
    init(_ local: LocalPlace, queue: Place.Queue? = nil) {
        let canEdit = queue != nil
        place = Place(local, queue: queue)
        fields = local.fields
        self.canEdit = canEdit
        isReadOnly = !canEdit
        communityAt = nil
        (hikes, publicHikeCount, otherHikeCount, isFavorite, canFavorite) = ([], 0, 0, false, false)
        (photos, requests) = (PlacePhotos(photos: [], limit: 0), [])
    }

    /// Partagé avec la communauté, peut-être depuis que la copie est faite : chacun peut proposer un changement.
    public func isShared(at date: Date = .now) -> Bool { !place.isPending || communityAt.map { $0 <= date } ?? false }

    /// Fiche d'une copie, modifiée depuis : ses photos restent.
    func with(_ local: LocalPlace) -> PlaceSheet { var sheet = self; (sheet.place, sheet.fields) = (place.with(local), local.fields); return sheet }
    /// Avec ma modification pas encore envoyée.
    func with(_ edit: PendingEdit) -> PlaceSheet { var sheet = self; (sheet.place, sheet.fields) = (place.with(edit), edit.fields.applied(from: edit.base, to: fields)); return sheet }
    public func with(photos: PlacePhotos) -> PlaceSheet { var sheet = self; sheet.photos = photos; return sheet }
    public func with(requests: [PlaceRequest]) -> PlaceSheet { var sheet = self; sheet.requests = requests; return sheet }
}

public struct PlacePhoto: Decodable, Identifiable, Equatable, Sendable {
    public enum Size: String, Sendable { case thumb, full }
    public let id: String
    /// Envoyée par moi, ou je suis administrateur ; sinon son retrait se demande.
    public let canDelete: Bool

    private enum Keys: String, CodingKey { case id, canDelete }
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        id = try values.decode(String.self, forKey: .id)
        canDelete = try values.decodeIfPresent(Bool.self, forKey: .canDelete) ?? false // absent d'une copie hors ligne
    }
}

public struct PlacePhotos: Decodable, Equatable, Sendable {
    public let photos: [PlacePhoto]
    public let limit: Int
    public var isFull: Bool { photos.count >= limit }
}

/// Demande à l'administrateur en attente (COM-05).
public struct PlaceRequest: Decodable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Decodable, Sendable { case edit, move, delete, photo }
    public let id: String
    public let kind: Kind
    /// Faite par moi : je peux l'annuler.
    public let isMine: Bool
    private enum CodingKeys: String, CodingKey { case id, kind, isMine = "mine" }
}

/// Changement à demander à l'administrateur.
public enum PlaceProposal: Equatable, Sendable {
    case edit(PlaceFields, from: PlaceFields)
    case move(Coordinate)
    case delete
    case photo(String)

    func body(comment: String) -> [String: JSONValue] {
        var body: [String: JSONValue] = switch self {
        case .edit(let fields, let former): ["kind": .text("edit"), "changes": .object(fields.changes(from: former))]
        case .move(let point): ["kind": .text("move"), "lat": .degrees(point.latitude), "lon": .degrees(point.longitude)]
        case .delete: ["kind": .text("delete")]
        case .photo(let id): ["kind": .text("photo"), "photo": .text(id)]
        }
        let comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        if !comment.isEmpty { body["comment"] = .text(comment) }
        return body
    }
}
