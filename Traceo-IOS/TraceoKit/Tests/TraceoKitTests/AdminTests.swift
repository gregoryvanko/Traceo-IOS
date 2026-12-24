import Foundation
import Testing
@testable import TraceoKit

struct AdminTests {
    private func client(_ expected: String, _ answer: String, status: Int = 200, body: NSDictionary? = nil) -> APIClient {
        nonisolated(unsafe) let body = body
        return APIClient(server: .standard, token: "t") { request in
            let url = request.url!
            #expect("\(request.httpMethod!) \(url.path())\(url.query().map { "?\($0)" } ?? "")" == expected)
            #expect(request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary } == body)
            return (Data(answer.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test func `utilisateurs : liste, chiffres, suppression`() async throws {
        let users = try await client("GET /api/admin/users", #"{"users":[{"id":"u","login":"lea","role":"user","createdAt":"2026-12-24T10:00:00.000Z","lastLoginAt":null,"lastSeenAt":null,"hikes":1,"bivouacs":2,"pois":3},{"id":"a","login":"chef","role":"admin"}]}"#).adminUsers().items
        #expect(users.map(\.isAdmin) == [false, true] && users[0].createdAt != nil && users[0].lastSeenAt == nil && users[0].pois == 3)
        let footprint = try await client("GET /api/admin/users/u/footprint", #"{"hikes":1,"bivouacs":0,"pois":0,"otherHikes":0,"kept":0,"keptHikes":0,"reviews":0}"#).adminFootprint(of: "u")
        #expect(footprint.hikes == 1)
        try await client("DELETE /api/admin/users/u", #"{"deleted":{}}"#).adminDelete(user: "u")
    }

    @Test func `listes globales, auteurs supprimés compris`() async throws {
        let hikes = try await client("GET /api/admin/hikes", #"{"hikes":[{"id":"h","title":"T","visibility":"public","owner":{"id":"x","login":null}}],"truncated":true}"#).adminHikes()
        #expect(hikes.isTruncated && hikes.items[0].hike.isPublic && hikes.items[0].owner == ContentOwner(id: "x", login: nil))
        let places = try await client("GET /api/admin/places", #"{"places":[{"id":"b","kind":"bivouac","name":"B","lat":50,"lon":4,"creator":{"id":"u","login":"lea"},"updatedAt":"2026-12-24T10:00:00.000Z","hikes":2},{"id":"w","kind":"water","name":"W","lat":50,"lon":4,"creator":{"id":"x","login":null}}],"truncated":false}"#).adminPlaces().items
        #expect(places.map(\.hikeCount) == [2, nil] && places[0].place.creator == "lea" && places[0].updatedAt != nil && places[1].place.creator == nil)
        let review = #"{"id":"r","rating":4,"comment":"Beau","visitedOn":null,"createdAt":"2026-12-24T10:00:00.000Z","updatedAt":"2026-12-24T10:00:00.000Z","author":{"id":"u","login":"lea"}"#
        let reviews = try await client("GET /api/admin/reviews", #"{"reviews":[\#(review),"target":{"kind":"hike","id":"h","title":"T","visibility":"private"}},\#(review),"target":{"kind":"bivouac","id":"b","title":"B"}}],"truncated":false}"#).adminReviews().items
        #expect(reviews.map(\.isHidden) == [true, false] && reviews.map(\.target) == [.hike("h"), .bivouac("b")] && reviews[0].review.author == "lea")
    }

    @Test func `demandes : quatre sortes, puis la réponse`() async throws {
        let common = #""place":{"id":"b","kind":"bivouac","name":"B","lat":50,"lon":4},"comment":"Merci","createdAt":"2026-12-24T10:00:00.000Z","mine":false,"requester":{"id":"u","login":"lea"}"#
        let current = #"{"id":"b","kind":"bivouac","name":"B","lat":50,"lon":4,"elevation":200,"description":"D","remarks":"","attributes":{"water":"yes","shelter":"unknown","flat":"no","tentCapacity":3}}"#
        let requests = try await client("GET /api/admin/requests", #"{"requests":[{"id":"1","kind":"move","lat":50.1,"lon":4.1,\#(common)},{"id":"2","kind":"delete",\#(common)},{"id":"3","kind":"photo","photo":"p",\#(common)},{"id":"4","kind":"edit","changes":{"name":"C","elevation":null,"attributes":{"water":"no","tentCapacity":null}},"current":\#(current),\#(common)}]}"#).adminRequests()
        #expect(requests.map(\.id) == ["1", "2", "3", "4"] && requests[0].requester.login == "lea" && requests[0].comment == "Merci")
        #expect(requests[0].change == .move(to: Coordinate(latitude: 50.1, longitude: 4.1)) && requests[1].change == .delete && requests[2].change == .photo("p"))
        guard case .edit(let former, let proposed) = requests[3].change else { return #expect(Bool(false)) }
        #expect(former.name == "B" && former.water == .yes && former.tents == 3 && former.elevation == 200)
        // Ce qui n'est pas proposé ne bouge pas ; `null` efface.
        #expect(proposed.name == "C" && proposed.water == .no && proposed.tents == nil && proposed.elevation == nil && proposed.flat == .no && proposed.description == "D")
        try await client("POST /api/admin/requests/1/accept", #"{"done":"move"}"#).answerRequest("1", accept: true)
        try await client("POST /api/admin/requests/2/refuse", "", status: 204).answerRequest("2", accept: false)
        await #expect(throws: APIError.tooClose(name: "Autre")) {
            try await client("POST /api/admin/requests/1/accept", #"{"error":{"code":"PLACE_TOO_CLOSE","message":"…","near":{"name":"Autre"}}}"#, status: 409).answerRequest("1", accept: true)
        }
    }

    @Test func `journal : lignes, détail et suite`() async throws {
        let page = try await client("GET /api/admin/logs?before=2026_x&user=-", #"""
        {"logs":[
        {"id":"1","date":"2026-12-24T10:00:00.000Z","user":{"id":"u","login":"lea"},"type":"request","method":"GET","url":"/api/hikes?a=1","status":200,"durationMs":12.5,"ip":"::ffff:10.0.0.1","userAgent":"Traceo-iOS/1"},
        {"id":"2","date":"2026-12-24T10:00:00.000Z","user":null,"type":"activity","action":"create","details":{"object":"hike","count":3,"list":[1,true,null]},"ip":"::1"},
        {"id":"3","date":"2026-12-24T10:00:00.000Z","user":{"id":"x","login":null},"type":"error","errorName":"TypeError","message":"oups","method":"PUT","url":"/api/x"}],"next":"n"}
        """#).adminLogs(LogFilter(author: .nobody), before: "2026_x")
        #expect(page.next == "n")
        #expect(page.logs.map(\.summary) == ["GET /api/hikes?a=1 → 200 · 12.5 ms", "create · hike", "TypeError : oups (PUT /api/x)"])
        #expect(page.logs.map(\.ip) == ["10.0.0.1", "::1", nil])
        #expect(page.logs[0].detail.contains("\"url\" : \"/api/hikes?a=1\"") && page.logs[0].detail.contains("\"user\" : \"lea\"") && !page.logs[0].detail.contains("\"id\""))
        #expect(page.logs[1].detail.contains("\"count\" : 3"))
    }

    @Test func `journal : filtres par jours entiers`() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Brussels"))
        var filter = LogFilter()
        #expect(filter.isEmpty && filter.parameters(calendar: calendar).isEmpty)
        let noon = Date(timeIntervalSince1970: 1_798_110_000) // 24/12/2026, 12 h à Bruxelles
        (filter.kind, filter.author, filter.ip, filter.from, filter.to) = (.error, .login("lea"), " 10.0 ", noon, noon)
        #expect(!filter.isEmpty)
        #expect(filter.parameters(calendar: calendar) == ["type": "error", "user": "lea", "ip": "10.0", "from": "2026-12-23T23:00:00Z", "to": "2026-12-24T23:00:00Z"])
    }

    @Test func `paramètres`() async throws {
        let answer = #"{"settings":{"placeDelayHours":24,"logRetentionDays":90},"defaults":{"placeDelayHours":24,"logRetentionDays":90},"limits":{"placeDelayHours":{"min":1,"max":720},"logRetentionDays":{"min":1,"max":365}}}"#
        #expect(try await client("GET /api/admin/settings", answer).appSettings().limits.placeDelayHours.max == 720)
        _ = try await client("PUT /api/admin/settings", answer, body: ["placeDelayHours": 12]).setAppSetting(.placeDelayHours, to: 12)
        let values = #"{"hiking_routes_preference":0.2,"SAC_scale_limit":3,"SAC_scale_preferred":1,"consider_elevation":false,"consider_noise":false,"consider_river":false,"consider_forest":false,"consider_town":false,"iswet":false,"allow_steps":true,"allow_ferries":true}"#
        let routing = "{\"settings\":\(values),\"defaults\":\(values)}"
        var settings = try await client("GET /api/admin/routing-settings", routing).routingSettings().settings
        #expect(settings.isValid && settings.allowsSteps && settings.hikingRoutesPreference == 0.2)
        settings.preferredDifficulty = 4
        #expect(!settings.isValid)
        let sent = try JSONSerialization.jsonObject(with: Data(values.replacing("\"iswet\":false", with: "\"iswet\":true").utf8)) as? NSDictionary
        (settings.preferredDifficulty, settings.avoidsMud) = (1, true)
        _ = try await client("PUT /api/admin/routing-settings", routing, body: sent).setRoutingSettings(settings)
    }

    @Test func `renommer sans toucher à la description`() async throws {
        await #expect(throws: APIError.server(status: 400, code: "INVALID_TITLE", retryAfter: nil)) {
            try await client("PATCH /api/hikes/h", #"{"error":{"code":"INVALID_TITLE","message":"…"}}"#, status: 400, body: ["title": "T"]).renameHike("h", to: "T")
        }
    }
}
