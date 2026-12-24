import Foundation

public enum APIError: Error, Equatable {
    /// Pas de réponse : réseau coupé, serveur arrêté, délai dépassé.
    case network
    /// Erreur de l'API : `code` est stable, `retryAfter` en secondes.
    case server(status: Int, code: String, retryAfter: Int?)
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

    public init(server: ServerAddress, token: String? = nil, userAgent: String) {
        // Rien sur le disque : ni cookies, ni réponses privées en cache.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: configuration, delegate: SameOriginRedirects(), delegateQueue: nil)
        self.init(server: server, token: token) { request in
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw APIError.notTraceo }
            return (data, response)
        }
    }

    public func with(token: String?) -> APIClient { APIClient(server: server, token: token, fetch: fetch) }

    // MARK: Compte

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

    public func me() async throws -> User {
        struct Answer: Decodable { let user: User }
        return try await (call("GET", "auth/me") as Answer).user
    }

    public func accountSummary() async throws -> AccountSummary { try await call("GET", "account/summary") }

    // MARK: Carte

    /// Description des tuiles du fond « Randonnée » (HTTPS seulement).
    public func vectorTilesURL() async throws -> URL {
        struct Answer: Decodable { struct Vector: Decodable { let url: URL }; let vector: Vector }
        let url = try await (call("GET", "map") as Answer).vector.url
        guard url.scheme == "https" else { throw APIError.notTraceo }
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

    public func track(ofHike id: String) async throws -> HikeTrack {
        struct Answer: Decodable { let hike: HikeTrack }
        return try await (call("GET", "hikes/\(id)") as Answer).hike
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

    // MARK: Appels

    private func call<Answer: Decodable>(_ method: String, _ path: String, query: [String: String] = [:], body: (any Encodable & Sendable)? = nil) async throws -> Answer {
        let data = try await send(method, path, query: query, body: body)
        do { return try JSONDecoder().decode(Answer.self, from: data) } catch { throw APIError.notTraceo }
    }

    @discardableResult
    private func send(_ method: String, _ path: String, query: [String: String] = [:], body: (any Encodable & Sendable)? = nil) async throws -> Data {
        var url = server.url.appending(path: "api/\(path)")
        if !query.isEmpty {
            // « + » voudrait dire « espace » pour le serveur : il est encodé aussi.
            let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "+&=;"))
            url.append(percentEncodedQuery: query.sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await fetch(request)
        } catch let error as APIError {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw APIError.network
        }
        guard (200..<300).contains(response.statusCode) else {
            struct Failure: Decodable { struct Detail: Decodable { let code: String }; let error: Detail }
            guard let failure = try? JSONDecoder().decode(Failure.self, from: data) else {
                // Page d'erreur d'un proxy devant un serveur arrêté : une panne, pas un autre site.
                throw response.statusCode >= 500 ? APIError.network : APIError.notTraceo
            }
            throw APIError.server(
                status: response.statusCode, code: failure.error.code,
                retryAfter: response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
            )
        }
        return data
    }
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
