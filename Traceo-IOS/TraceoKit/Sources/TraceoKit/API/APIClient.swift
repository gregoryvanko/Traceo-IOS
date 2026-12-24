import Foundation

public enum APIError: Error, Equatable {
    /// Pas de réponse : réseau coupé, serveur arrêté, délai dépassé.
    case network
    /// Erreur de l'API : `code` est stable, `retryAfter` en secondes.
    case server(status: Int, code: String, retryAfter: Int?)
    /// COM-10 : un point du même type à moins de 50 m. `name` est `nil` s'il n'est pas encore public.
    case tooClose(name: String?)
    /// Une réponse, mais pas celle d'un serveur Traceo.
    case notTraceo

    public var code: String? {
        if case .server(_, let code, _) = self { code } else { nil }
    }
    /// Seul ce cas ferme la session : une panne ne doit jamais déconnecter.
    public var isExpiredSession: Bool { code == "UNAUTHENTICATED" }
}

/// API d'un serveur Traceo. Le jeton n'est envoyé qu'à ce serveur.
public struct APIClient: Sendable {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    public let server: ServerAddress
    private let token: String?
    private let fetch: Fetch

    public init(server: ServerAddress, token: String? = nil, fetch: @escaping Fetch) {
        self.server = server
        self.token = token
        self.fetch = fetch
    }

    public init(server: ServerAddress, token: String? = nil, userAgent: String, protocols: [AnyClass] = []) {
        // Rien sur le disque : ni cookies, ni réponses privées en cache.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.protocolClasses = protocols + (configuration.protocolClasses ?? [])
        let session = URLSession(configuration: configuration, delegate: SameOriginRedirects(), delegateQueue: nil)
        self.init(server: server, token: token) { request in
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw APIError.notTraceo }
            return (data, response)
        }
    }

    public func with(token: String?) -> APIClient { APIClient(server: server, token: token, fetch: fetch) }

    // MARK: Compte

    /// Traceo répond-il ? Échoue aussi quand sa base de données est en panne.
    public func health() async throws { try await send("GET", "health", timeout: 8) }

    /// Sert aussi à reconnaître un serveur Traceo, avant de lui envoyer un mot de passe.
    public func legal() async throws -> LegalInfo { try await call("GET", "legal") }

    public func logIn(login: String, password: String) async throws -> SignedIn {
        try await call("POST", "auth/login", body: ["login": login, "password": password])
    }

    public func signUp(login: String, email: String, password: String, acceptTerms: Bool, language: String) async throws -> SignedIn {
        struct Body: Encodable { let login, email, password: String; let acceptCgu: Bool; let lang: String }
        return try await call("POST", "auth/signup", body: Body(login: login, email: email, password: password, acceptCgu: acceptTerms, lang: language))
    }

    public func requestPasswordReset(login: String, language: String) async throws {
        try await send("POST", "auth/forgot-password", body: ["login": login, "lang": language])
    }

    public func resendVerification(language: String) async throws {
        try await send("POST", "auth/resend-verification", body: ["lang": language])
    }

    public func logOut() async throws { try await send("POST", "auth/logout") }

    public func me(timeout: Double? = nil) async throws -> User {
        struct Answer: Decodable { let user: User }
        return try await (call("GET", "auth/me", timeout: timeout) as Answer).user
    }

    public func accountSummary() async throws -> AccountSummary { try await call("GET", "account/summary") }

    /// T-07 : archive ZIP de toutes les données du compte ; une par minute au plus.
    public func exportAccount(language: String) async throws -> DownloadedFile {
        let (data, response) = try await answer("GET", "account/export", query: ["lang": language], timeout: 300)
        return DownloadedFile(name: fileName(response, type: "zip", default: "traceo.zip"), data: data)
    }

    public func accountFootprint() async throws -> AccountFootprint { try await call("GET", "account/footprint") }

    /// `login` : le pseudo retapé, contrôlé aussi par le serveur.
    public func deleteAccount(login: String) async throws { try await send("POST", "account/delete", body: ["login": login], timeout: 60) }

    public func markHelpSeen(_ topic: HelpTopic) async throws { try await send("POST", "account/help-seen", body: ["help": topic.rawValue]) }

    // MARK: Carte

    /// Description des tuiles du fond « Randonnée » (HTTPS seulement).
    public func vectorTilesURL() async throws -> URL {
        struct Answer: Decodable { struct Vector: Decodable { let url: URL }; let vector: Vector }
        let url = try await (call("GET", "map") as Answer).vector.url
        guard url.scheme == "https" || ServerAddress.isLocal(host: url.host()) else { throw APIError.notTraceo }
        return url
    }

    /// Randonnées de la zone : leurs traces, ou seulement leurs départs.
    public func hikes(in area: BoundingBox, ranges: [String: String] = [:], startsOnly: Bool) async throws -> AreaContent<MapHike> {
        struct Answer: Decodable { let hikes: [MapHike]; let truncated: Bool }
        var query = ranges.merging(["bbox": area.parameter]) { $1 }
        if startsOnly { query["markers"] = "1" }
        let answer: Answer = try await call("GET", "hikes", query: query)
        return AreaContent(items: answer.hikes, isTruncated: answer.truncated)
    }

    /// Bivouacs et POI de la zone, les derniers modifiés d'abord.
    public func places(in area: BoundingBox) async throws -> AreaContent<Place> {
        struct Bivouacs: Decodable { let bivouacs: [Place]; let truncated: Bool }
        struct Pois: Decodable { let pois: [Place]; let truncated: Bool }
        async let first: Bivouacs = call("GET", "bivouacs", query: ["bbox": area.parameter])
        async let second: Pois = call("GET", "pois", query: ["bbox": area.parameter])
        let (bivouacs, pois) = try await (first, second)
        return AreaContent(items: (bivouacs.bivouacs + pois.pois).sorted { $0.updatedAt > $1.updatedAt }, isTruncated: bivouacs.truncated || pois.truncated)
    }

    /// Lieux portant ce nom, les plus proches de `center` d'abord (A-06).
    public func findPlaces(_ text: String, near center: Coordinate, language: String) async throws -> [FoundPlace] {
        struct Answer: Decodable { let places: [FoundPlace] }
        let locale = Locale(identifier: "en_US_POSIX")
        return try await (call("GET", "geocode", query: [
            "q": text, "lang": language,
            "lat": String(format: "%.4f", locale: locale, center.latitude), "lon": String(format: "%.4f", locale: locale, center.longitude),
        ]) as Answer).places
    }

    // MARK: Randonnées et enregistrements

    /// Randonnée lisible par ce compte, avec son profil et ses étapes déjà calculés.
    public func openHike(_ id: String) async throws -> OpenedHike {
        struct Answer: Decodable { let hike: Hike }
        return OpenedHike(try await (call("GET", "hikes/\(id)") as Answer).hike)
    }

    public func myHikes(sortedBy sort: HikeSort) async throws -> [HikeSummary] {
        struct Answer: Decodable { let hikes: [HikeSummary] }
        return try await (call("GET", "hikes", query: ["sort": sort.rawValue]) as Answer).hikes
    }

    /// Mes bivouacs et POI, partout, les derniers modifiés d'abord.
    public func myPlaces() async throws -> AreaContent<OwnPlace> {
        struct Answer: Decodable { let places: [OwnPlace]; let truncated: Bool }
        let answer: Answer = try await call("GET", "account/places")
        return AreaContent(items: answer.places, isTruncated: answer.truncated)
    }

    public func favorites() async throws -> [PublicItem] {
        struct Answer: Decodable { let favorites: [PublicItem] }
        return try await (call("GET", "account/favorites") as Answer).favorites
    }

    /// A-64 : toute la randonnée, ou une seule étape (à partir de 0).
    public func exportGPX(ofHike id: String, format: GPXFormat, stage: Int? = nil, language: String) async throws -> DownloadedFile {
        var query = ["format": format.rawValue, "lang": language]
        if let stage { query["stage"] = String(stage) }
        let (data, response) = try await answer("GET", "hikes/\(id)/gpx", query: query)
        let type = stage == nil && format == .files ? "zip" : "gpx"
        return DownloadedFile(name: fileName(response, type: type, default: "traceo.\(type)"), data: data)
    }

    // MARK: Hors ligne

    public func offlineSummary(ofHike id: String) async throws -> OfflineSummary {
        try await call("GET", "hikes/\(id)/offline", query: ["summary": "1"], timeout: 30)
    }

    /// Ce qu'il faut garder pour suivre la randonnée sans réseau (`OfflinePlan`), tel que le serveur l'envoie.
    public func offlinePlan(ofHike id: String) async throws -> Data { try await send("GET", "hikes/\(id)/offline", timeout: 60) }

    /// 100 randonnées au plus.
    public func offlineStatuses(_ ids: [String]) async throws -> [OfflineStatus] {
        struct Answer: Decodable { let hikes: [OfflineStatus] }
        return try await (call("GET", "account/offline-hikes", query: ["ids": ids.joined(separator: ",")], timeout: 8) as Answer).hikes
    }

    // MARK: Création et modification

    private struct HikeAnswer: Decodable { let hike: Hike }

    public func createHike(title: String, description: String) async throws -> OpenedHike {
        OpenedHike(try await (call("POST", "hikes", body: ["title": title, "description": description]) as HikeAnswer).hike)
    }

    public func updateHike(_ id: String, title: String, description: String) async throws -> Hike {
        try await (call("PATCH", "hikes/\(id)", body: ["title": title, "description": description]) as HikeAnswer).hike
    }

    public func renameHike(_ id: String, to title: String) async throws -> Hike {
        try await (call("PATCH", "hikes/\(id)", body: ["title": title]) as HikeAnswer).hike
    }

    /// B-02 : une randonnée publique a toujours une description, qui part avec la publication.
    public func publishHike(_ id: String, description: String) async throws -> Hike {
        try await (call("PATCH", "hikes/\(id)", body: ["visibility": "public", "description": description]) as HikeAnswer).hike
    }

    public func unpublishHike(_ id: String) async throws -> Hike {
        try await (call("PATCH", "hikes/\(id)", body: ["visibility": "private"]) as HikeAnswer).hike
    }

    public func deleteHike(_ id: String) async throws { try await send("DELETE", "hikes/\(id)") }

    public func saveTrack(_ track: Track, ofHike id: String, language: String) async throws -> SavedTrack {
        try await call("PUT", "hikes/\(id)/track", query: ["lang": language], body: track, timeout: 60)
    }

    /// Un segment sur les sentiers.
    public func route(from: Coordinate, to: Coordinate) async throws -> [TrackPoint] {
        struct Point: Encodable { let lat, lon: Double; init(_ point: Coordinate) { (lat, lon) = (point.latitude, point.longitude) } }
        struct Answer: Decodable { let coordinates: [TrackPoint] }
        return try await (call("POST", "route", body: ["from": Point(from), "to": Point(to)]) as Answer).coordinates
    }

    public func renameBivouac(_ id: String, to name: String) async throws -> Place {
        struct Answer: Decodable { let bivouac: Place }
        return try await (call("PATCH", "bivouacs/\(id)", body: ["name": name]) as Answer).bivouac
    }

    /// A-60 à A-62, A-67 : le fichier est envoyé tel quel. `hike` : ajouté à la fin de cette randonnée.
    public func importGPX(_ file: Data, name: String, choice: GPXChoice? = nil, into hike: String? = nil, language: String) async throws -> GPXImport {
        struct Choices: Decodable { let tracks: [GPXTrack] }
        var query = ["name": name, "lang": language]
        if let choice { query["tracks"] = choice.parameter }
        // Une trace sans altitude demande jusqu'à mille calculs au serveur.
        let (data, response) = try await exchange("POST", hike.map { "hikes/\($0)/import" } ?? "hikes/import", query: query, content: (file, "application/gpx+xml"), timeout: 300)
        if response.statusCode == 409, let choices = try? JSONDecoder().decode(Choices.self, from: data) { return .needsChoice(choices.tracks) }
        try check(data, response)
        guard let answer = try? JSONDecoder().decode(HikeAnswer.self, from: data) else { throw APIError.notTraceo }
        return .done(OpenedHike(answer.hike))
    }

    // MARK: Bivouacs et POI

    private struct SheetAnswer: Decodable {
        let sheet: PlaceSheet
        let isReused: Bool
        let isKnown: Bool
        private enum Keys: String, CodingKey { case bivouac, poi, reused, known }
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Keys.self)
            sheet = try values.decodeIfPresent(PlaceSheet.self, forKey: .bivouac) ?? values.decode(PlaceSheet.self, forKey: .poi)
            isReused = try values.decodeIfPresent(Bool.self, forKey: .reused) ?? false
            isKnown = try values.decodeIfPresent(Bool.self, forKey: .known) ?? false
        }
    }

    func path(_ kind: Place.Kind, _ id: String) -> String { "\(kind == .bivouac ? "bivouacs" : "pois")/\(id)" }

    public func openPlace(_ kind: Place.Kind, _ id: String) async throws -> PlaceSheet {
        try await (call("GET", path(kind, id)) as SheetAnswer).sheet
    }

    /// `key` : tirée une fois par saisie ; un envoi répété ne crée pas de doublon. `forTrack` : un bivouac à moins
    /// de 50 m est repris à la place (`isReused`). `isKnown` : créé par un envoi précédent de la même saisie.
    public func createPlace(_ fields: PlaceFields, at point: Coordinate, key: UUID, forTrack: Bool = false) async throws -> (sheet: PlaceSheet, isReused: Bool, isKnown: Bool) {
        var body = fields.changes(from: PlaceFields(kind: fields.kind))
        body["clientId"] = .text(key.uuidString)
        body["lat"] = .degrees(point.latitude)
        body["lon"] = .degrees(point.longitude)
        if fields.kind != .bivouac { body["type"] = .text(fields.kind.rawValue) }
        if forTrack { body["forTrack"] = .flag(true) }
        let answer: SheetAnswer = try await call("POST", fields.kind == .bivouac ? "bivouacs" : "pois", body: body)
        return (answer.sheet, answer.isReused, answer.isKnown)
    }

    public func updatePlace(_ sheet: PlaceSheet, to fields: PlaceFields) async throws -> PlaceSheet {
        try await (call("PATCH", path(sheet.place.kind, sheet.place.id), body: fields.changes(from: sheet.fields)) as SheetAnswer).sheet
    }

    public func movePlace(_ place: Place, to point: Coordinate) async throws -> PlaceSheet {
        let body: [String: JSONValue] = ["lat": .degrees(point.latitude), "lon": .degrees(point.longitude)]
        return try await (call("PATCH", path(place.kind, place.id), body: body, timeout: 30) as SheetAnswer).sheet
    }

    public func deletePlace(_ place: Place) async throws { try await send("DELETE", path(place.kind, place.id)) }

    private struct RequestsAnswer: Decodable { let requests: [PlaceRequest] }

    /// Demandes en attente sur ce point, la nouvelle comprise.
    public func propose(_ proposal: PlaceProposal, on place: Place, comment: String) async throws -> [PlaceRequest] {
        try await (call("POST", "\(path(place.kind, place.id))/requests", body: proposal.body(comment: comment)) as RequestsAnswer).requests
    }

    public func cancelRequest(_ id: String, on place: Place) async throws -> [PlaceRequest] {
        try await (call("DELETE", "\(path(place.kind, place.id))/requests/\(id)") as RequestsAnswer).requests
    }

    /// `jpeg` : préparée par `PhotoFile`.
    public func addPhoto(_ jpeg: Data, to place: Place) async throws -> PlacePhotos {
        let (data, response) = try await exchange("POST", "\(path(place.kind, place.id))/photos", query: [:], content: (jpeg, "image/jpeg"), timeout: 120)
        try check(data, response)
        return try decode(data)
    }

    public func deletePhoto(_ id: String, of place: Place) async throws -> PlacePhotos {
        try await call("DELETE", "\(path(place.kind, place.id))/photos/\(id)")
    }

    public func photo(_ id: String, of place: Place, size: PlacePhoto.Size) async throws -> Data {
        try await answer("GET", "\(path(place.kind, place.id))/photos/\(id)/\(size.rawValue)", timeout: 60).0
    }

    // MARK: Communauté

    /// `parameters` : ceux de `SearchCriteria` ; pages à partir de 1.
    public func search(_ parameters: [String: String], page: Int) async throws -> PublicPage {
        try await call("GET", "search", query: parameters.merging(["page": String(page)]) { $1 })
    }

    public func profile(of login: String) async throws -> UserProfile {
        struct Answer: Decodable { let user: UserProfile }
        return try await (call("GET", "users/\(login)") as Answer).user
    }

    public func publicContent(of login: String, _ kind: PublicKind, page: Int) async throws -> PublicPage {
        try await call("GET", "users/\(login)/\(kind.rawValue)", query: ["page": String(page)])
    }

    public func setFavorite(_ isFavorite: Bool, _ item: SharedItem) async throws {
        let target = switch item {
        case .hike(let id): "hikes/\(id)"
        case .place(let place): path(place.kind, place.id)
        }
        try await send(isFavorite ? "PUT" : "DELETE", "\(target)/favorite")
    }

    public func reviews(of target: ReviewTarget, page: Int = 1) async throws -> ReviewPage {
        try await call("GET", target.path, query: ["page": String(page)])
    }

    /// `id` : avis à modifier ; `nil` : nouvel avis.
    public func saveReview(_ draft: ReviewDraft, id: String? = nil, on target: ReviewTarget) async throws {
        try await send(id == nil ? "POST" : "PATCH", id.map { "\(target.path)/\($0)" } ?? target.path, body: draft.body)
    }

    public func deleteReview(_ id: String, on target: ReviewTarget) async throws { try await send("DELETE", "\(target.path)/\(id)") }

    // MARK: Appels

    func call<Answer: Decodable>(_ method: String, _ path: String, query: [String: String] = [:], body: (any Encodable & Sendable)? = nil, timeout: Double? = nil) async throws -> Answer {
        try decode(await send(method, path, query: query, body: body, timeout: timeout))
    }

    private func decode<Answer: Decodable>(_ data: Data) throws -> Answer {
        do { return try JSONDecoder().decode(Answer.self, from: data) } catch { throw APIError.notTraceo }
    }

    @discardableResult
    func send(_ method: String, _ path: String, query: [String: String] = [:], body: (any Encodable & Sendable)? = nil, timeout: Double? = nil) async throws -> Data {
        try await answer(method, path, query: query, body: body, timeout: timeout).0
    }

    private func answer(_ method: String, _ path: String, query: [String: String] = [:], body: (any Encodable & Sendable)? = nil, timeout: Double? = nil) async throws -> (Data, HTTPURLResponse) {
        let content = try body.map { (try JSONEncoder().encode($0), "application/json") }
        let (data, response) = try await exchange(method, path, query: query, content: content, timeout: timeout)
        try check(data, response)
        return (data, response)
    }

    /// Le nom vient du serveur : jamais un chemin, ni un autre type de fichier.
    private func fileName(_ response: HTTPURLResponse, type: String, default name: String) -> String {
        let given = response.suggestedFilename.map { URL(filePath: $0).lastPathComponent } ?? ""
        return given.hasSuffix(".\(type)") ? given : name
    }

    private func exchange(_ method: String, _ path: String, query: [String: String], content: (data: Data, type: String)?, timeout: Double?) async throws -> (Data, HTTPURLResponse) {
        var url = server.url.appending(path: "api/\(path)")
        if !query.isEmpty {
            // « + » voudrait dire « espace » pour le serveur : il est encodé aussi.
            let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "+&=;"))
            url.append(percentEncodedQuery: query.sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let timeout { request.timeoutInterval = timeout }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let content {
            request.httpBody = content.data
            request.setValue(content.type, forHTTPHeaderField: "Content-Type")
        }
        do {
            return try await fetch(request)
        } catch let error as APIError {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw APIError.network
        }
    }

    private func check(_ data: Data, _ response: HTTPURLResponse) throws {
        guard !(200..<300).contains(response.statusCode) else { return }
        struct Failure: Decodable { struct Near: Decodable { let name: String? }; struct Detail: Decodable { let code: String; let near: Near? }; let error: Detail }
        guard let failure = try? JSONDecoder().decode(Failure.self, from: data) else {
            // Page d'erreur d'un proxy devant un serveur arrêté : une panne, pas un autre site.
            throw response.statusCode >= 500 ? APIError.network : APIError.notTraceo
        }
        if failure.error.code == "PLACE_TOO_CLOSE" { throw APIError.tooClose(name: failure.error.near.map { $0.name ?? "" }) }
        throw APIError.server(
            status: response.statusCode, code: failure.error.code,
            retryAfter: response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
        )
    }
}

/// Trace d'un fichier GPX qui en contient plusieurs.
public struct GPXTrack: Decodable, Identifiable, Equatable, Sendable {
    public let index: Int
    public let name: String?
    /// En mètres.
    public let distance: Double
    public var id: Int { index }
}

/// A-62 : tout fusionner (une trace, une étape), ou n'en garder qu'une.
public enum GPXChoice: Hashable, Sendable {
    case all, one(Int)
    var parameter: String { switch self { case .all: "all"; case .one(let index): String(index) } }
}

public enum GPXImport: Sendable {
    case done(OpenedHike)
    case needsChoice([GPXTrack])
}

/// Une redirection vers un autre site recevrait le mot de passe ou le jeton : elle est refusée.
private final class SameOriginRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        let (from, to) = (task.originalRequest?.url, request.url)
        return from?.scheme == to?.scheme && from?.host() == to?.host() && from?.port == to?.port ? request : nil
    }
}

private extension URL {
    mutating func append(percentEncodedQuery query: String) {
        guard var parts = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return }
        parts.percentEncodedQuery = query
        if let url = parts.url { self = url }
    }
}
