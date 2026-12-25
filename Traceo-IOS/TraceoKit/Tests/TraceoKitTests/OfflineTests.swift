import Foundation
import Synchronization
import Testing
@testable import TraceoKit

struct OfflineTests {
    private struct Fixture: Decodable {
        struct Case: Decodable { let format: GPXFormatName, stage: Int?, lang, name, content: String }
        enum GPXFormatName: String, Decodable { case tracks, segments }
        let plan: OfflinePlan
        let cases: [Case]
    }
    private static let url = Bundle.module.url(forResource: "Fixtures/offline", withExtension: "json")!
    /// La réponse du serveur, comme elle arrive ; `tiles` : autant de tuiles de zoom 14.
    private static func plan(tiles: Int = 10, version: String = "7") throws -> Data {
        var plan = (try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any])["plan"] as! [String: Any]
        plan["zone"] = ["tiles": (0..<tiles).map { [14, $0, 0] }]
        plan["version"] = version
        return try JSONSerialization.data(withJSONObject: plan)
    }

    @Test func `même fichier GPX que l'application web`() throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: Self.url))
        let time = Date(timeIntervalSince1970: 1798107630.4)
        for wanted in fixture.cases {
            let file = GPXExport.file(OpenedHike(fixture.plan.hike), places: fixture.plan.places, format: wanted.format == .tracks ? .tracks : .segments, stage: wanted.stage, language: wanted.lang, time: time)
            #expect(file?.name == wanted.name)
            #expect(file.map { String(decoding: $0.data, as: UTF8.self) } == wanted.content)
        }
        #expect(GPXExport.file(OpenedHike(fixture.plan.hike), places: [], format: .tracks, stage: 9, language: "fr") == nil)
    }

    // MARK: Téléchargement

    private final class Source: Sendable {
        let calls = Mutex<[String]>([])
        let running = Mutex((now: 0, most: 0))
        /// Statut, ou `nil` pour une coupure, d'après le numéro de l'appel et l'adresse.
        let answer: @Sendable (Int, String) -> Int?
        init(_ answer: @escaping @Sendable (Int, String) -> Int? = { _, _ in 200 }) { self.answer = answer }

        func fetch(_ url: URL) async throws -> (Data, Int) {
            let number = calls.withLock { $0.append(url.path()); return $0.count }
            running.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
            defer { running.withLock { $0.now -= 1 } }
            try await Task.sleep(for: .milliseconds(2))
            guard let status = answer(number, url.path()) else { throw URLError(.networkConnectionLost) }
            return (Data("tuile".utf8), status)
        }
    }

    private func store() -> OfflineStore { OfflineStore(root: .temporaryDirectory.appending(path: "offline-\(UUID().uuidString)")) }
    private func download(_ store: OfflineStore, _ source: Source, template: String = "https://tuiles.test/2026/{z}/{x}/{y}", photos: Bool = false, limits: OfflineDownload.Limits = .standard) -> OfflineDownload {
        var download = OfflineDownload(store: store, userID: "u1", template: template, withPhotos: photos, fetchTile: source.fetch) { _, id, size in Data("\(id)-\(size.rawValue)".utf8) }
        download.limits = limits
        download.retryDelay = .zero
        return download
    }

    @Test func `complet, vérifié, quatre demandes à la fois`() async throws {
        let store = store(), source = Source { _, path in path.contains("/3/") ? 404 : 200 }
        defer { store.deleteAll() }
        #expect(try await download(store, source, photos: true).run(plan: Self.plan()) { _, _ in } == .ready)
        #expect(source.calls.withLock(\.count) == 10 && source.running.withLock(\.most) == 4)
        let pack = try #require(store.packs().first)
        #expect(pack.status == .ready && pack.count == 12 && pack.title == "L'été à <Dinant> & Cœur" && pack.savedAt != nil)
        #expect(store.tile(TileID(z: 14, x: 0, y: 0)) == Data("tuile".utf8))
        #expect(store.tile(TileID(z: 14, x: 3, y: 0)) == Data() && store.tile(TileID(z: 14, x: 99, y: 0)) == nil)
        #expect(store.photo("p1", .full) == Data("p1-full".utf8) && store.plan(pack)?.places.count == 2)
        // Un fichier qui manque : la copie n'est plus « prête ».
        store.remove("t-14-1-0", pack.key)
        #expect(store.packs().first?.status == .partial)
    }

    @Test func `coupure : seul le reste est redemandé`() async throws {
        let store = store(), cut = Source { number, _ in number > 5 ? nil : 200 }
        defer { store.deleteAll() }
        await #expect(throws: OfflineDownload.Problem.map) { try await download(store, cut).run(plan: Self.plan()) { _, _ in } }
        let pack = try #require(store.packs().first), kept = store.names(pack.key).count
        #expect(pack.status == .partial && (1...5).contains(kept))
        let source = Source()
        #expect(try await download(store, source).run(plan: Self.plan()) { _, _ in } == .ready)
        #expect(source.calls.withLock(\.count) == 10 - kept && store.packs().count == 1)
    }

    @Test func `point modifié puis supprimé pendant le suivi : la copie suit`() async throws {
        let store = store()
        defer { store.deleteAll() }
        _ = try await download(store, Source()).run(plan: Self.plan()) { _, _ in }
        func places() throws -> [PlaceSheet] {
            let pack = try #require(store.packs().first)
            return store.places(pack, try #require(store.plan(pack)))
        }
        let former = try places(), sheet = try #require(former.first { !$0.photos.photos.isEmpty })
        var fields = sheet.fields
        fields.name = "Renommé"
        let point = Coordinate(latitude: 45, longitude: 6)
        let changed = PlaceSheet(LocalPlace(id: sheet.place.id, fields: fields, at: point, creatorID: "u1", creator: "alice"))
        store.add(changed, to: try #require(store.packs().first))
        let kept = try #require(try places().first { $0.place.id == sheet.place.id })
        #expect(kept.place.name == "Renommé" && kept.fields == fields && kept.place.coordinate == point && kept.photos == sheet.photos && kept.place.isPending == sheet.place.isPending)
        #expect(try places().count == former.count)
        store.remove(place: sheet.place.id, from: try #require(store.packs().first))
        #expect(try places().map(\.place.id) == former.map(\.place.id).filter { $0 != sheet.place.id })
    }

    @Test func `limite atteinte, puis suite ; mise à jour sans tout reprendre`() async throws {
        let store = store(), source = Source()
        defer { store.deleteAll() }
        let limits = OfflineDownload.Limits(tiles: 6)
        #expect(try await download(store, source, limits: limits).run(plan: Self.plan()) { _, _ in } == .more)
        #expect(store.packs().first?.status == .partial)
        #expect(try await download(store, source, limits: limits).run(plan: Self.plan()) { _, _ in } == .ready)
        let first = try #require(store.packs().first)
        #expect(try await download(store, source).run(plan: Self.plan(tiles: 12, version: "8")) { _, _ in } == .ready)
        let packs = store.packs()
        #expect(source.calls.withLock(\.count) == 12 && packs.count == 1 && packs[0].key != first.key && packs[0].version == "8" && packs[0].count == 12)
        // La source a changé la date de sa carte : tout est repris.
        #expect(try await download(store, source, template: "https://tuiles.test/2027/{z}/{x}/{y}").run(plan: Self.plan(tiles: 12)) { _, _ in } == .ready)
        #expect(source.calls.withLock(\.count) == 24)
    }

    @Test func `pause : rien n'est perdu ni annoncé prêt`() async throws {
        let store = store(), source = Source()
        defer { store.deleteAll() }
        let download = download(store, source), plan = try Self.plan(tiles: 400)
        let task = Task { try await download.run(plan: plan) { _, _ in } }
        while source.calls.withLock(\.count) < 20 { try await Task.sleep(for: .milliseconds(1)) }
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        #expect(store.packs().first?.status == .partial)
    }

    @Test func `la carte de l'appareil passe avant la source`() async throws {
        let source = VectorTileSource(sourceURL: { throw URLError(.notConnectedToInternet) }, saved: { $0.x == 1 ? Data() : nil }) { _ in throw URLError(.notConnectedToInternet) }
        #expect(try await source.tile(TileID(z: 14, x: 1, y: 0)).layers.isEmpty)
        await #expect(throws: (any Error).self) { try await source.tile(TileID(z: 14, x: 2, y: 0)) }
    }

    @Test func `état sur le serveur`() async throws {
        let client = APIClient(server: .standard, token: "t") { request in
            #expect(request.url?.path() == "/api/account/offline-hikes" && request.url?.query(percentEncoded: false) == "ids=a,b")
            return (Data(#"{"hikes":[{"id":"a","available":true,"version":"3"},{"id":"b","available":false,"version":null}]}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        #expect(try await client.offlineStatuses(["a", "b"]).map(\.isAvailable) == [true, false])
    }
}

/// Mêmes cas que test/pending-places.test.js.
@MainActor struct PendingTests {
    private final class Server {
        var answers: [Result<PendingPlaces.Sent, any Error>] = []
        var created: [(fields: PlaceFields, at: Coordinate, key: UUID)] = []
        var updated: [PlaceFields] = []
        var sent: [String] = [], refused: [String] = []
        var isOnline = true
        var onCall: (Int) -> Void = { _ in }
    }
    private static let point = Coordinate(latitude: 45, longitude: 6)
    private static var fields: PlaceFields { var fields = PlaceFields(kind: .water); fields.name = "Source"; return fields }
    private static func created(_ id: String, known: Bool = false) -> Result<PendingPlaces.Sent, any Error> {
        .success((PlaceSheet(LocalPlace(id: id, fields: fields, at: point, creatorID: "alice", creator: nil)), known))
    }

    private func setup(_ server: Server, file: URL = .temporaryDirectory.appending(path: "pending-\(UUID().uuidString).json")) -> PendingPlaces {
        var service = PendingPlaces.Service { fields, point, key in
            server.created.append((fields, point, key))
            server.onCall(server.created.count)
            return try (server.answers.isEmpty ? .failure(APIError.network) : server.answers.removeFirst()).get()
        } update: { sheet, fields, _ in
            server.updated.append(fields)
            return sheet
        }
        service.retryDelay = .milliseconds(5)
        let pending = PendingPlaces(file: file, service: service) { server.isOnline }
        pending.userID = "alice"
        pending.onSent = { server.sent.append($1.place.id) }
        pending.onRefused = { server.refused.append($0.refusal?.code ?? "") }
        return pending
    }
    @discardableResult private func add(_ pending: PendingPlaces, at point: Coordinate = point) throws -> PendingPlace {
        try pending.add(Self.fields, at: point, key: UUID(), creator: "alice", hikeID: nil)
    }

    @Test func `gardé après la fermeture, envoyé au retour du réseau, puis effacé`() async throws {
        let file = URL.temporaryDirectory.appending(path: "pending-\(UUID().uuidString).json"), server = Server()
        server.isOnline = false
        let first = setup(server, file: file)
        let entry = try add(first)
        await first.sync()
        #expect(server.created.isEmpty)
        server.isOnline = true
        server.answers = [Self.created("p1")]
        let second = setup(server, file: file)
        #expect(second.list == [entry] && PendingPlace.isLocal(entry.id))
        await second.sync()
        #expect(server.created[0].key == entry.key && server.created[0].fields.name == "Source" && server.sent == ["p1"] && second.list.isEmpty)
        #expect(setup(server, file: file).list.isEmpty)
    }

    @Test func `réponse perdue : renvoyé seul avec la même clé`() async throws {
        let server = Server()
        server.answers = [.failure(APIError.network), Self.created("p1", known: true)]
        let pending = setup(server)
        try add(pending)
        await pending.sync()
        #expect(pending.list.count == 1)
        for _ in 0..<200 where !pending.list.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(pending.list.isEmpty && server.created.count == 2 && server.created[0].key == server.created[1].key && server.updated.isEmpty)
    }

    @Test func `session expirée, panne ou portail : jamais effacé`() {
        for error in [APIError.server(status: 401, code: "UNAUTHENTICATED", retryAfter: nil), .server(status: 502, code: "X", retryAfter: nil), .server(status: 429, code: "TOO_MANY_REQUESTS", retryAfter: 9), .notTraceo, .network] {
            #expect(PendingPlaces.isTemporary(error))
        }
        #expect(!PendingPlaces.isTemporary(APIError.tooClose(name: nil)) && !PendingPlaces.isTemporary(APIError.server(status: 400, code: "NAME_REQUIRED", retryAfter: nil)))
    }

    @Test func `refusé : gardé avec la raison, les autres partent ; modifié, il repart`() async throws {
        let server = Server()
        server.answers = [.failure(APIError.tooClose(name: "Fontaine")), Self.created("p2")]
        let pending = setup(server), entry = try add(pending)
        try add(pending, at: Coordinate(latitude: 46, longitude: 6))
        await pending.sync()
        #expect(server.refused == ["PLACE_TOO_CLOSE"] && server.sent == ["p2"] && pending.find(entry.id)?.refusal?.error == .tooClose(name: "Fontaine"))
        await pending.sync()
        #expect(server.created.count == 2)
        try pending.update(entry.id, point: Coordinate(latitude: 45.01, longitude: 6))
        server.answers = [Self.created("p1")]
        await pending.sync()
        #expect(server.created[2].at.latitude == 45.01 && server.created[2].fields.name == "Source" && pending.list.isEmpty)
    }

    @Test func `modifié pendant l'envoi : la modification suit`() async throws {
        let server = Server()
        server.answers = [Self.created("p1"), Self.created("p1", known: true)]
        let pending = setup(server), entry = try add(pending)
        var changed = Self.fields
        changed.name = "Source froide"
        server.onCall = { if $0 == 1 { try? pending.update(entry.id, fields: changed) } }
        await pending.sync()
        #expect(server.created.count == 2 && server.updated.map(\.name) == ["Source froide"] && server.sent == ["p1"] && pending.list.isEmpty)
    }

    @Test func `un autre compte ne voit, n'envoie ni n'efface ces points`() async throws {
        let server = Server(), pending = setup(server)
        try add(pending)
        pending.userID = "bob"
        await pending.sync()
        pending.clear()
        #expect(pending.list.isEmpty && server.created.isEmpty)
        pending.userID = "alice"
        #expect(pending.list.count == 1)
        pending.clear()
        #expect(pending.list.isEmpty)
    }

    @Test func `règle des 50 m, par type`() {
        let known = [PlaceSheet(LocalPlace(id: "x", fields: Self.fields, at: Coordinate(latitude: 45.0003, longitude: 6), creatorID: "u", creator: nil)).place]
        #expect(PendingPlaces.near(Self.point, .water, among: known)?.id == "x")
        #expect(PendingPlaces.near(Self.point, .danger, among: known) == nil)
        #expect(PendingPlaces.near(Coordinate(latitude: 45.001, longitude: 6), .water, among: known) == nil)
    }
}
