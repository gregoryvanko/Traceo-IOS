import Foundation
import Testing
@testable import TraceoKit

struct ServerAddressTests {
    @Test(arguments: [
        ("traceo.vanko.be", "https://traceo.vanko.be"),
        ("  HTTPS://Traceo.Vanko.be/ ", "https://traceo.vanko.be"),
        ("https://traceo.vanko.be:443", "https://traceo.vanko.be"),
        ("traceo.test:8443", "https://traceo.test:8443"),
        ("localhost:3000", "http://localhost:3000"),
        ("http://127.0.0.1:3000", "http://127.0.0.1:3000"),
    ]) func `adresse complétée`(typed: String, expected: String) throws {
        #expect(try ServerAddress(typed).url.absoluteString == expected)
    }

    @Test(arguments: ["", "traceo", "deux mots.be", "ftp://traceo.be", "https://moi:secret@traceo.be", "traceo.be/chemin", "traceo.be?x=1"])
    func `adresse refusée`(typed: String) {
        #expect(throws: ServerAddress.Problem.invalid) { try ServerAddress(typed) }
    }

    @Test(arguments: ["http://traceo.vanko.be", "http://localhost.pirate.be", "http://192.168.1.10"])
    func `HTTP refusé hors de cette machine`(typed: String) {
        #expect(throws: ServerAddress.Problem.insecure) { try ServerAddress(typed) }
    }

    @Test func `forme courte et textes juridiques`() throws {
        #expect(ServerAddress.standard.display == "traceo.vanko.be")
        #expect(ServerAddress.standard.page(.terms, language: "en").absoluteString == "https://traceo.vanko.be/legal/terms.en.html")
        #expect(ServerAddress.standard.page(.privacy, language: "de").absoluteString == "https://traceo.vanko.be/legal/privacy.fr.html")
    }
}

struct APIClientTests {
    private func client(token: String? = nil, status: Int = 200, headers: [String: String] = [:], _ body: String,
                        check: @escaping @Sendable (URLRequest) -> Void = { _ in }) -> APIClient {
        APIClient(server: .standard, token: token) { request in
            check(request)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
        }
    }

    @Test func `connexion : corps envoyé, compte lu, champs inconnus ignorés`() async throws {
        let answer = #"{"token":"t","user":{"id":"1","login":"Marie","role":"user","email":"m@a.be","emailVerified":false,"cguVersion":"2026-12-22","helpSeen":[]}}"#
        let signedIn = try await client(answer) { request in
            #expect(request.url?.absoluteString == "https://traceo.vanko.be/api/auth/login")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect((try? JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data())) == ["login": "marie", "password": "motdepasse"])
        }.logIn(login: "marie", password: "motdepasse")
        #expect(signedIn.user.login == "Marie")
        #expect(signedIn.user.needsEmailVerification)
    }

    @Test func `administrateur sans e-mail`() async throws {
        let user = try await client(token: "t", #"{"user":{"id":"1","login":"a","role":"admin","email":null,"emailVerified":false}}"#) {
            #expect($0.value(forHTTPHeaderField: "Authorization") == "Bearer t")
        }.me()
        #expect(user.isAdmin && !user.needsEmailVerification)
    }

    @Test func `compte bloqué : code et délai`() async {
        await #expect(throws: APIError.server(status: 429, code: "ACCOUNT_LOCKED", retryAfter: 840)) {
            try await client(status: 429, headers: ["Retry-After": "840"], #"{"error":{"code":"ACCOUNT_LOCKED","message":"…"}}"#).logIn(login: "a", password: "b")
        }
    }

    @Test func `seul un jeton refusé ferme la session, pas une panne ni un mauvais mot de passe`() {
        #expect(APIError.server(status: 401, code: "UNAUTHENTICATED", retryAfter: nil).isExpiredSession)
        #expect(!APIError.server(status: 401, code: "INVALID_CREDENTIALS", retryAfter: nil).isExpiredSession)
        #expect(!APIError.server(status: 500, code: "INTERNAL_ERROR", retryAfter: nil).isExpiredSession)
        #expect(!APIError.network.isExpiredSession)
    }

    @Test func `un autre site n'est pas pris pour Traceo ; un proxy sans serveur est une panne`() async {
        await #expect(throws: APIError.notTraceo) { try await client("<html>").legal() }
        await #expect(throws: APIError.notTraceo) { try await client(status: 404, "<html>").legal() }
        await #expect(throws: APIError.network) { try await client(status: 502, "Bad Gateway").legal() }
    }

    @Test func `sans réseau`() async {
        let client = APIClient(server: .standard) { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: APIError.network) { try await client.me() }
    }

    @Test func `source du fond : HTTPS seulement`() async throws {
        #expect(try await client(#"{"vector":{"url":"https://t.test/planet"}}"#).vectorTilesURL().host() == "t.test")
        await #expect(throws: APIError.notTraceo) { try await client(#"{"vector":{"url":"http://t.test/planet"}}"#).vectorTilesURL() }
    }

    @Test func `règles du compte`() {
        #expect(AccountRules.isValidLogin("Marie_b-1") && !AccountRules.isValidLogin("ab") && !AccountRules.isValidLogin("é_accent"))
        #expect(AccountRules.isValidPassword("12345678") && !AccountRules.isValidPassword("1234567"))
        #expect(AccountRules.isValidEmail("a@b.be") && !AccountRules.isValidEmail("a@b") && !AccountRules.isValidEmail("a b@c.be"))
    }
}
