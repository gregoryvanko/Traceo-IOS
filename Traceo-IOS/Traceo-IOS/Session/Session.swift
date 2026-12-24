import Foundation
import Observation
import TraceoKit

/// Serveur choisi et compte connecté.
@Observable final class Session {
    enum State: Equatable {
        case starting
        /// Un jeton est gardé, mais le serveur ne répond pas.
        case unreachable
        case signedOut
        case signedIn(User)
    }

    private(set) var state = State.starting
    private(set) var server: ServerAddress
    private(set) var api: APIClient
    /// À montrer une fois sur l'écran de connexion (session expirée).
    var notice: String?
    /// À montrer une fois dans l'application (compte créé).
    var welcome: String?
    /// Fichier GPX ouvert depuis une autre app.
    var receivedFile: GPXImporter.File?

    let connection = Connection()
    /// Ouverte d'après l'appareil : le serveur n'a pas encore reconnu le jeton.
    private(set) var isUnverified = false
    /// En suivi, une session expirée ne ferme rien : elle attend la fin.
    @ObservationIgnored var holdsExpiry = false { didSet { if !holdsExpiry, isExpired { expire() } } }
    @ObservationIgnored private var isExpired = false
    /// Aides ouvertes depuis le lancement.
    @ObservationIgnored private var helpSeen: Set<HelpTopic> = []

    @ObservationIgnored private let tokens = TokenStore()
    @ObservationIgnored private let defaults = UserDefaults.standard
    private static let serverKey = "server", userKey = "user"

    init() {
        let saved = defaults.string(forKey: Self.serverKey)
        if saved == nil { tokens.removeAll() }
        let server = saved.flatMap { try? ServerAddress($0) } ?? .standard
        self.server = server
        api = APIClient(server: server, userAgent: Self.userAgent)
        connection.probe = { [weak self] in
            guard let self else { return true }
            do { try await api.health(); return true } catch { return false }
        }
    }

    /// Compte gardé pour ouvrir l'app sans réseau : ni jeton, ni adresse e-mail.
    private var savedUser: User? {
        get { defaults.data(forKey: Self.userKey).flatMap { try? JSONDecoder().decode(User.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0.identity) }, forKey: Self.userKey) }
    }

    static let userAgent = "Traceo-iOS/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")"

    var user: User? { if case .signedIn(let user) = state { user } else { nil } }

    /// Au lancement et par « Réessayer ».
    func resume() async {
        guard let token = tokens.token(for: server) else { return state = .signedOut }
        state = .starting
        api = api.with(token: token)
        // Une randonnée est suivie : elle se rouvre aussitôt, sans attendre le serveur.
        if let savedUser, FollowMemory.saved?.userID == savedUser.id {
            isUnverified = true
            return state = .signedIn(savedUser)
        }
        do {
            opened(try await api.me(timeout: 8))
        } catch let error as APIError where error.isExpiredSession {
            expire()
        } catch {
            connection.lost()
            guard let savedUser else { return state = .unreachable }
            isUnverified = true
            state = .signedIn(savedUser)
        }
    }

    private func opened(_ user: User) {
        connection.answered()
        isUnverified = false
        savedUser = user
        state = .signedIn(user)
    }

    /// Une fois le serveur de retour.
    func verify() async { if isUnverified { try? await refreshUser() } }

    /// Reconnaît le serveur avant tout envoi de mot de passe, puis le retient.
    func use(_ address: ServerAddress) async throws {
        let client = APIClient(server: address, userAgent: Self.userAgent)
        _ = try await client.legal()
        server = address
        api = client
        defaults.set(address.url.absoluteString, forKey: Self.serverKey)
    }

    func logIn(login: String, password: String) async throws {
        accept(try await api.logIn(login: login, password: password))
    }

    func signUp(login: String, email: String, password: String, acceptTerms: Bool) async throws {
        let answer = try await api.signUp(login: login, email: email, password: password, acceptTerms: acceptTerms, language: Language.current)
        welcome = String(localized: "Compte créé. Un lien de confirmation a été envoyé à votre adresse e-mail.")
        accept(answer)
    }

    private func accept(_ answer: SignedIn) {
        tokens.save(answer.token, for: server)
        api = api.with(token: answer.token)
        notice = nil
        opened(answer.user)
    }

    /// Le jeton est effacé de l'appareil même si le serveur ne répond pas.
    func logOut() async {
        let client = api
        FollowMemory.saved = nil
        holdsExpiry = false
        forget()
        try? await client.logOut()
    }

    /// `false` tant que l'aide n'a jamais été ouverte par ce compte (T-17) ; sans serveur, on ne sait pas.
    func needsHelp(_ topic: HelpTopic) -> Bool {
        guard let user, !isUnverified, connection.isOnline else { return false }
        return !helpSeen.contains(topic) && !(user.helpSeen ?? []).contains(topic.rawValue)
    }

    func helpShown(_ topic: HelpTopic) {
        guard helpSeen.insert(topic).inserted, user?.helpSeen?.contains(topic.rawValue) != true else { return }
        Task { try? await guarded { try await $0.markHelpSeen(topic) } }
    }

    /// CGU-04, PC-03 : les textes ont changé depuis la dernière visite sur cet appareil.
    func legalTextsChanged() async -> Bool {
        guard let user, let info = try? await api.legal() else { return false }
        let current = [info.terms.version, info.privacy.version]
        let key = "legal.\(server.url.absoluteString)"
        if let seen = defaults.stringArray(forKey: key) { if seen == current { return false } }
        // Rien de noté ici : le compte vient d'accepter ces conditions, ou n'en a pas (administrateur).
        else if user.cguVersion == nil || user.cguVersion == info.terms.version {
            defaults.set(current, forKey: key)
            return false
        }
        defaults.set(current, forKey: key)
        return true
    }

    /// T-07 : sans retour possible. `login` : pseudo retapé.
    func deleteAccount(login: String) async throws {
        try await guarded { try await $0.deleteAccount(login: login) }
        FollowMemory.saved = nil
        holdsExpiry = false
        forget()
        notice = String(localized: "Votre compte et vos données ont été supprimés.")
    }

    func refreshUser() async throws {
        let user = try await guarded { try await $0.me() }
        if self.user != nil { opened(user) }
    }

    /// Appel d'un compte connecté : un jeton refusé ramène à la connexion.
    func guarded<Answer: Sendable>(_ call: (APIClient) async throws -> Answer) async throws -> Answer {
        do {
            let answer = try await call(api)
            connection.answered()
            return answer
        } catch let error as APIError {
            if error.isExpiredSession, user != nil { expire() }
            if error == .network { connection.check() }
            throw error
        }
    }

    private func expire() {
        if holdsExpiry { return isExpired = true }
        forget()
        notice = String(localized: "Votre session a expiré. Reconnectez-vous.")
    }

    private func forget() {
        tokens.remove(for: server)
        api = api.with(token: nil)
        welcome = nil
        savedUser = nil
        helpSeen = []
        (isUnverified, isExpired) = (false, false)
        state = .signedOut
    }
}

enum Language {
    /// Langue affichée par l'app, « fr » ou « en » : e-mails, textes juridiques et noms de la carte la suivent.
    static var current: String { Bundle.main.preferredLocalizations.first == "en" ? "en" : "fr" }
}

/// Texte d'une erreur, dans les mêmes mots que l'application web.
func message(for error: any Error) -> String {
    switch error {
    case ServerAddress.Problem.insecure:
        return String(localized: "Adresse refusée : la connexion doit être sécurisée (https).")
    case PublishingProblem.unsavedTrack:
        return String(localized: "Les dernières modifications ne sont pas enregistrées : la randonnée n'est pas publiée. Réessayez.")
    case is ServerAddress.Problem:
        return String(localized: "Adresse de serveur invalide.")
    case APIError.network:
        return String(localized: "Le serveur ne répond pas. Vérifiez votre connexion et l'adresse du serveur.")
    case APIError.notTraceo:
        return String(localized: "Cette adresse ne répond pas comme un serveur Traceo.")
    case APIError.tooClose(nil):
        return String(localized: "Un point du même type est en cours de création à moins de 50 m.")
    case APIError.tooClose(let name?):
        return name.isEmpty ? String(localized: "Un point du même type existe déjà à moins de 50 m.") : String(localized: "Un point du même type existe déjà à moins de 50 m : « \(name) ».")
    case APIError.server(_, "ACCOUNT_LOCKED", let seconds):
        let minutes = max(1, Int((Double(seconds ?? 900) / 60).rounded(.up)))
        return String(localized: "Trop d'échecs de connexion. Réessayez dans \(minutes) min.")
    case APIError.server(_, let code, _):
        switch code {
        case "INVALID_CREDENTIALS": return String(localized: "Pseudo ou mot de passe incorrect.")
        case "INVALID_LOGIN": return String(localized: "Pseudo invalide : 3 à 30 caractères, lettres, chiffres, _ et -.")
        case "INVALID_EMAIL": return String(localized: "Adresse e-mail invalide.")
        case "INVALID_PASSWORD": return String(localized: "Le mot de passe doit contenir au moins 8 caractères.")
        case "CGU_NOT_ACCEPTED": return String(localized: "Vous devez accepter les conditions générales d'utilisation.")
        case "LOGIN_TAKEN": return String(localized: "Ce pseudo est déjà pris.")
        case "EMAIL_RECENTLY_SENT": return String(localized: "Un e-mail vient d'être envoyé. Réessayez dans une minute.")
        case "ALREADY_VERIFIED": return String(localized: "Votre adresse e-mail est déjà vérifiée.")
        case "UNAUTHENTICATED": return String(localized: "Votre session a expiré. Reconnectez-vous.")
        case "GEOCODING_QUOTA": return String(localized: "La recherche de lieux a atteint sa limite pour aujourd'hui. La carte reste utilisable.")
        case "GEOCODING_UNAVAILABLE": return String(localized: "La recherche de lieux est momentanément indisponible. La carte reste utilisable.")
        case "HIKE_NOT_FOUND": return String(localized: "Cette randonnée n'est plus disponible.")
        case "OFFLINE_FORBIDDEN": return String(localized: "Seules vos randonnées et les randonnées publiques peuvent être gardées sur l'appareil.")
        case "OFFLINE_ZONE_TOO_LARGE": return String(localized: "Cette randonnée est trop longue pour être gardée sur l'appareil.")
        case "HIKE_WITHOUT_TRACK": return String(localized: "Cette randonnée n'a pas encore de trace.")
        case "HIKE_READ_ONLY": return String(localized: "Cette randonnée est celle d'un autre : elle se consulte, sans modification.")
        case "PUBLISH_INCOMPLETE": return String(localized: "Une randonnée publique doit avoir un titre et une description.")
        case "PUBLISH_WITHOUT_TRACK": return String(localized: "Pour être publiée, une randonnée doit avoir une trace.")
        case "PUBLISH_FORBIDDEN": return String(localized: "Seul l'auteur peut publier sa randonnée.")
        case "FAVORITE_NOT_ALLOWED": return String(localized: "Seuls une randonnée publique, un bivouac ou un POI communautaire d'un autre peuvent être mis en favori.")
        case "USER_NOT_FOUND": return String(localized: "Cet utilisateur n'existe plus.")
        case "INVALID_VISIT_DATE": return String(localized: "Date de passage invalide : elle ne peut pas être dans le futur.")
        case "REVIEW_NOT_ALLOWED": return String(localized: "Un avis se donne sur la randonnée publique d'un autre ou sur un bivouac communautaire.")
        case "REVIEW_NOT_FOUND": return String(localized: "Cet avis n'existe plus.")
        case "REVIEW_EXISTS": return String(localized: "Vous avez déjà donné votre avis : modifiez-le.")
        case "INVALID_TITLE": return String(localized: "Le titre est obligatoire (120 caractères au plus).")
        case "INVALID_DESCRIPTION": return String(localized: "La description est trop longue (5 000 caractères au plus).")
        case "INVALID_TEXT": return String(localized: "Texte trop long (5 000 caractères au plus).")
        case "NAME_REQUIRED", "INVALID_NAME": return String(localized: "Le nom est obligatoire (120 caractères au plus).")
        case "PLACE_LOCKED": return String(localized: "Ce point est partagé : le modifier passe par une demande à l'administrateur.")
        case "BIVOUAC_NOT_FOUND", "POI_NOT_FOUND": return String(localized: "Ce point n'est plus disponible.")
        case "INVALID_REQUEST": return String(localized: "Demande refusée : le commentaire ne peut pas dépasser 500 caractères.")
        case "REQUEST_PENDING": return String(localized: "Vous avez déjà une demande de ce type en attente.")
        case "REQUEST_NOT_NEEDED": return String(localized: "Vous pouvez faire ce changement vous-même.")
        case "PHOTO_LOCKED": return String(localized: "Cette photo a été envoyée par un autre utilisateur : demandez son retrait à l'administrateur.")
        case "PHOTO_LIMIT_REACHED": return String(localized: "Nombre maximal de photos atteint.")
        case "PHOTO_NOT_FOUND": return String(localized: "Cette photo n'existe plus.")
        case "PHOTO_TOO_LARGE": return String(localized: "Photo trop lourde : 10 Mo au plus.")
        case "INVALID_PHOTO", "EMPTY_PHOTO", "UNSUPPORTED_PHOTO_FORMAT": return String(localized: "Cette image est illisible.")
        case "GPX_INVALID": return String(localized: "Ce fichier n'est pas un GPX valide.")
        case "GPX_EMPTY": return String(localized: "Ce fichier ne contient ni trace ni route.")
        case "GPX_TOO_LARGE": return String(localized: "Ce fichier a trop de points (500 points de passage au plus).")
        case "EXPORT_TOO_FREQUENT": return String(localized: "Vous venez de demander un export. Réessayez dans une minute.")
        case "LOGIN_MISMATCH": return String(localized: "Le pseudo tapé n'est pas le vôtre.")
        case "CANNOT_DELETE_ADMIN": return String(localized: "Le compte administrateur ne peut pas être supprimé.")
        case "REQUEST_NOT_FOUND": return String(localized: "Cette demande n'existe plus (déjà traitée, ou point supprimé).")
        case "INVALID_LOG_FILTER": return String(localized: "Ces filtres ne sont pas valables.")
        case "INVALID_SETTINGS", "INVALID_ROUTING_SETTINGS": return String(localized: "Cette valeur est refusée par le serveur.")
        case "FORBIDDEN": return String(localized: "Réservé à l'administrateur.")
        case "TOO_MANY_REQUESTS": return String(localized: "Trop de demandes en peu de temps. Réessayez dans une minute.")
        default: break
        }
    default: break
    }
    return String(localized: "Une erreur est survenue. Réessayez dans un instant.")
}
