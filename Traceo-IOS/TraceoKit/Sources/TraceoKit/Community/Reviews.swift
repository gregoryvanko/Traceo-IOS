import Foundation

/// Note moyenne d'un contenu ; sans avis, `average` est `nil`.
public struct ReviewSummary: Decodable, Equatable, Sendable {
    public let average: Double?
    public let count: Int
    /// Dernier avis écrit ou modifié.
    public let lastAt: Date?

    public static let none = ReviewSummary(average: nil, count: 0, lastAt: nil)
    private init(average: Double?, count: Int, lastAt: Date?) { (self.average, self.count, self.lastAt) = (average, count, lastAt) }

    private enum Keys: String, CodingKey { case average, count, lastAt }
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        average = try values.decodeIfPresent(Double.self, forKey: .average)
        count = try values.decodeIfPresent(Int.self, forKey: .count) ?? 0
        lastAt = try values.decodeIfPresent(String.self, forKey: .lastAt).flatMap(Date.init(api:))
    }
}

/// Avis sur une randonnée publique ou un bivouac communautaire (B-30, B-31).
public struct Review: Decodable, Identifiable, Equatable, Sendable {
    public let id: String
    /// De 1 à 5.
    public let rating: Int
    public let comment: String
    /// Jour de passage, à midi dans le calendrier de l'appareil.
    public let visitedOn: Date?
    public let updatedAt: Date?
    /// `nil` : utilisateur supprimé.
    public let author: String?
    public let isMine: Bool
    public let canDelete: Bool

    private enum Keys: String, CodingKey { case id, rating, comment, visitedOn, updatedAt, author, mine, canDelete }
    private struct Author: Decodable { let login: String? }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        id = try values.decode(String.self, forKey: .id)
        rating = try values.decode(Int.self, forKey: .rating)
        comment = try values.decode(String.self, forKey: .comment)
        visitedOn = try values.decodeIfPresent(String.self, forKey: .visitedOn).flatMap(Day.date)
        updatedAt = try values.decodeIfPresent(String.self, forKey: .updatedAt).flatMap(Date.init(api:))
        author = try values.decodeIfPresent(Author.self, forKey: .author)?.login
        isMine = try values.decodeIfPresent(Bool.self, forKey: .mine) ?? false
        canDelete = try values.decodeIfPresent(Bool.self, forKey: .canDelete) ?? false
    }
}

/// Avis en cours d'écriture.
public struct ReviewDraft: Equatable, Sendable {
    public static let commentLimit = 2000
    public var rating: Int?
    public var comment = ""
    public var visitedOn: Date?

    public init() {}
    public init(_ review: Review) { (rating, comment, visitedOn) = (review.rating, review.comment, review.visitedOn) }

    private var text: String { comment.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var isTooLong: Bool { text.utf16.count > Self.commentLimit }
    public var isValid: Bool { rating != nil && !text.isEmpty && !isTooLong }

    var body: [String: JSONValue] {
        ["rating": .number(rating), "comment": .text(text), "visitedOn": visitedOn.map { .text(Day.text($0)) } ?? .number(nil)]
    }
}

/// Ce qui reçoit des avis.
public enum ReviewTarget: Hashable, Sendable {
    case hike(String), bivouac(String)
    var path: String { switch self { case .hike(let id): "hikes/\(id)/reviews"; case .bivouac(let id): "bivouacs/\(id)/reviews" } }
}

/// Une page d'avis : le mien à part, puis ceux des autres, les derniers d'abord.
public struct ReviewPage: Decodable, Equatable, Sendable {
    public let summary: ReviewSummary
    public let canReview: Bool
    public let mine: Review?
    public let reviews: [Review]
    public let hasMore: Bool
    private enum CodingKeys: String, CodingKey { case summary, canReview, mine, reviews, hasMore = "more" }
}

/// Jour sans heure ni fuseau, « AAAA-MM-JJ ».
enum Day {
    private static var calendar: Calendar { Calendar(identifier: .gregorian) }

    static func date(_ text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    static func text(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
