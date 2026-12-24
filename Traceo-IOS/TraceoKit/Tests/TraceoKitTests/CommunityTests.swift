import Foundation
import Testing
@testable import TraceoKit

struct CommunityTests {
    private static let summary = #"{"average":4.3,"count":3,"lastAt":"2026-12-24T10:00:00.000Z"}"#
    private static let hike = #"{"id":"h","title":"Tour","visibility":"public","distance":5000,"ascent":120,"stageCount":2,"reviews":\#(summary),"author":{"id":"u","login":"lea"},"mine":false}"#
    private static let place = #"{"id":"b","kind":"bivouac","name":"Lac","lat":50,"lon":4,"elevation":200,"creator":{"id":"u"},"pending":false,"reviews":{"average":null,"count":0,"lastAt":null}}"#
    private static let review = #"{"id":"r","rating":4,"comment":"Beau","visitedOn":"2026-12-01","createdAt":"2026-12-24T10:00:00.000Z","updatedAt":"2026-12-24T10:00:00.000Z","author":{"id":"u","login":"lea"},"mine":true,"canDelete":true}"#

    /// `expected` : « MÉTHODE chemin?paramètres ».
    private func client(_ expected: String, status: Int = 200, _ answer: String, body: NSDictionary? = nil) -> APIClient {
        nonisolated(unsafe) let body = body
        return APIClient(server: .standard, token: "t") { request in
            let url = request.url!
            #expect("\(request.httpMethod!) \(url.path())\(url.query().map { "?\($0)" } ?? "")" == expected)
            #expect(request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary } == body)
            return (Data(answer.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test func `critères d'une recherche de randonnées`() throws {
        var criteria = SearchCriteria()
        #expect(try criteria.parameters(in: nil) == ["kind": "hikes"])
        (criteria.text, criteria.withBivouac, criteria.minRating, criteria.placeKind) = ("  lac & bois ", true, 4.5, .water)
        criteria.ranges.distance = .init(min: 5, max: 12.5)
        #expect(criteria.hasHikeFilters)
        #expect(try criteria.parameters(in: BoundingBox(west: 4, south: 50, east: 5, north: 51)) == [
            "kind": "hikes", "q": "lac & bois", "bivouacs": "1", "rating": "4.5", "distance": "5000,12500",
            "bbox": BoundingBox(west: 4, south: 50, east: 5, north: 51).parameter,
        ])
        criteria.ranges.stages = .init(min: 4, max: 2)
        #expect(throws: HikeRanges.Problem.inverted) { try criteria.parameters(in: nil) }
        // Les filtres des randonnées ne gênent pas la recherche des points.
        criteria.kind = .places
        #expect(try criteria.parameters(in: nil) == ["kind": "places", "q": "lac & bois", "types": "water"])
        criteria.kind = .hikes
        criteria.clearHikeFilters()
        #expect(!criteria.hasHikeFilters)
        criteria.minRating = 4
        #expect(try criteria.parameters(in: nil)["rating"] == "4")
    }

    @Test func `résultats et contenu d'un profil`() async throws {
        let hikes = try await client("GET /api/search?kind=hikes&page=2&q=lac", #"{"hikes":[\#(Self.hike)],"page":2,"more":true}"#).search(["kind": "hikes", "q": "lac"], page: 2)
        guard case .hike(let hike) = hikes.items.first else { Issue.record("randonnée attendue"); return }
        #expect(hikes.hasMore && hike.author == "lea" && !hike.isMine && hike.reviews.average == 4.3 && hike.reviews.count == 3)
        let places = try await client("GET /api/users/lea/places?page=1", #"{"places":[\#(Self.place)],"page":1,"more":false}"#).publicContent(of: "lea", .places, page: 1)
        guard case .place(let place) = places.items.first else { Issue.record("point attendu"); return }
        #expect(!places.hasMore && place.creatorID == "u" && place.reviews == .none)
        let user = try await client("GET /api/users/lea", #"{"user":{"id":"u","login":"lea","since":"2026-12","hikes":2,"places":1}}"#).profile(of: "lea")
        #expect(user.since == "2026-12" && user.hikes == 2 && user.places == 1)
    }

    @Test func `publier et rendre privée`() async throws {
        let answer = #"{"hike":{"id":"h","title":"Tour","description":"Deux jours","visibility":"public","publishedAt":"2026-12-24T10:00:00.000Z","favorite":true}}"#
        let hike = try await client("PATCH /api/hikes/h", answer, body: ["visibility": "public", "description": "Deux jours"]).publishHike("h", description: "Deux jours")
        #expect(hike.isPublic && hike.publishedAt != nil && hike.isFavorite)
        _ = try await client("PATCH /api/hikes/h", answer, body: ["visibility": "private"]).unpublishHike("h")
        await #expect(throws: APIError.server(status: 400, code: "PUBLISH_WITHOUT_TRACK", retryAfter: nil)) {
            try await client("PATCH /api/hikes/h", status: 400, #"{"error":{"code":"PUBLISH_WITHOUT_TRACK","message":"…"}}"#, body: ["visibility": "public", "description": "x"]).publishHike("h", description: "x")
        }
    }

    @Test func `favoris`() async throws {
        let bivouac = try JSONDecoder().decode(Place.self, from: Data(Self.place.utf8))
        try await client("PUT /api/hikes/h/favorite", #"{"favorite":true}"#).setFavorite(true, .hike("h"))
        try await client("DELETE /api/bivouacs/b/favorite", status: 204, "").setFavorite(false, .place(bivouac))
    }

    @Test func `avis : lecture`() async throws {
        let page = try await client("GET /api/bivouacs/b/reviews?page=1", #"{"summary":\#(Self.summary),"canReview":false,"mine":\#(Self.review),"reviews":[],"page":1,"more":false}"#).reviews(of: .bivouac("b"))
        let mine = try #require(page.mine)
        #expect(page.summary.count == 3 && page.summary.lastAt != nil && !page.canReview && !page.hasMore)
        #expect(mine.isMine && mine.canDelete && mine.rating == 4)
        #expect(Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: try #require(mine.visitedOn)) == DateComponents(year: 2026, month: 12, day: 1))
    }

    @Test func `avis : écrire, modifier, supprimer`() async throws {
        var draft = ReviewDraft()
        #expect(!draft.isValid)
        (draft.rating, draft.comment) = (5, " \n")
        #expect(!draft.isValid)
        draft.comment = " Superbe \n"
        #expect(draft.isValid)
        try await client("POST /api/hikes/h/reviews", status: 201, "{}", body: ["rating": 5, "comment": "Superbe", "visitedOn": NSNull()]).saveReview(draft, on: .hike("h"))
        // Le jour repart tel qu'il est venu, quel que soit le fuseau.
        let edited = ReviewDraft(try JSONDecoder().decode(Review.self, from: Data(Self.review.utf8)))
        try await client("PATCH /api/hikes/h/reviews/r", "{}", body: ["rating": 4, "comment": "Beau", "visitedOn": "2026-12-01"]).saveReview(edited, id: "r", on: .hike("h"))
        try await client("DELETE /api/hikes/h/reviews/r", "{}").deleteReview("r", on: .hike("h"))
        draft.comment = String(repeating: "a", count: 2001)
        #expect(draft.isTooLong && !draft.isValid)
    }

    @Test func `liens de partage, comme l'application web`() throws {
        let water = try JSONDecoder().decode(Place.self, from: Data(#"{"id":"w","kind":"water","name":"S","lat":50,"lon":4}"#.utf8))
        #expect(ServerAddress.standard.link(to: .hike("h")).absoluteString == "https://traceo.vanko.be/#hike=h")
        #expect(ServerAddress.standard.link(to: .place(water)).absoluteString == "https://traceo.vanko.be/#poi=w")
        #expect(try ServerAddress("localhost:3000").link(to: .hike("h")).absoluteString == "http://localhost:3000/#hike=h")
    }
}

struct AccountTests {
    private func client(_ expected: String, _ answer: String, headers: [String: String] = [:], body: [String: String]? = nil) -> APIClient {
        APIClient(server: .standard, token: "t") { request in
            let url = request.url!
            #expect("\(request.httpMethod!) \(url.path())\(url.query().map { "?\($0)" } ?? "")" == expected)
            #expect(request.httpBody.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } == body)
            return (Data(answer.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)!)
        }
    }

    @Test func `export, empreinte, suppression et aides du compte`() async throws {
        let file = try await client("GET /api/account/export?lang=fr", "zip", headers: ["Content-Disposition": "attachment; filename=\"traceo-lea.zip\""]).exportAccount(language: "fr")
        #expect(file.name == "traceo-lea.zip" && file.data == Data("zip".utf8))
        let odd = try await client("GET /api/account/export?lang=en", "zip", headers: ["Content-Disposition": "attachment; filename=\"../x.sh\""]).exportAccount(language: "en")
        #expect(odd.name == "traceo.zip")
        let footprint = try await client("GET /api/account/footprint", #"{"hikes":1,"bivouacs":2,"pois":3,"otherHikes":4,"kept":5,"keptHikes":6,"reviews":7}"#).accountFootprint()
        #expect(footprint == AccountFootprint(hikes: 1, bivouacs: 2, pois: 3, otherHikes: 4, kept: 5, keptHikes: 6, reviews: 7))
        try await client("POST /api/account/delete", "{}", body: ["login": "Lea"]).deleteAccount(login: "Lea")
        try await client("POST /api/account/help-seen", #"{"helpSeen":["map"]}"#, body: ["help": "map"]).markHelpSeen(.map)
        // Un compte gardé par une version précédente se relit.
        let old = try JSONDecoder().decode(User.self, from: Data(#"{"id":"u","login":"lea","role":"user","emailVerified":true}"#.utf8))
        #expect(old.helpSeen == nil && old.identity == old)
    }

    @Test func `trace gardée tant que le serveur ne l'a pas reçue`() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let track = Track().adding(Coordinate(latitude: 50, longitude: 4), mode: .routed).adding(Coordinate(latitude: 50.1, longitude: 4.2), mode: .free)
        let drafts = TrackDrafts(root: root, userID: "u"), draft = TrackDraft(id: "h", title: "Tour", track: track)
        drafts.keep(draft)
        #expect(await drafts.draft(of: "h") == draft)
        #expect(await TrackDrafts(root: root, userID: "u").all() == [draft])
        #expect(await TrackDrafts(root: root, userID: "autre").all().isEmpty)
        drafts.keep(draft)
        drafts.remove("h")
        #expect(await drafts.draft(of: "h") == nil)
        drafts.keep(draft)
        drafts.removeAll()
        #expect(await drafts.all().isEmpty)
    }
}
