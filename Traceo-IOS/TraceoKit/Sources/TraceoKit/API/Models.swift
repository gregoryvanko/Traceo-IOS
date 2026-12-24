import Foundation

public struct User: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable { case user, admin }

    public let id: String
    public let login: String
    public let role: Role
    /// Absente pour l'administrateur.
    public let email: String?
    public let emailVerified: Bool

    public var isAdmin: Bool { role == .admin }
    /// Ce que l'appareil garde pour ouvrir l'app sans réseau : pas d'adresse e-mail.
    public var identity: User { User(id: id, login: login, role: role, email: nil, emailVerified: emailVerified) }
    /// Sans adresse vérifiée, pas de réinitialisation du mot de passe (T-16).
    public var needsEmailVerification: Bool { !isAdmin && email != nil && !emailVerified }
}

/// Réponse de la connexion et de l'inscription. `token` est un secret : trousseau seulement, jamais dans un journal.
public struct SignedIn: Decodable, Sendable {
    public let token: String
    public let user: User
}

public struct LegalInfo: Decodable, Equatable, Sendable {
    public struct Text: Decodable, Equatable, Sendable { public let version: String }
    public let terms: Text
    public let privacy: Text
    public let placeDelayHours: Int
}

/// Mes chiffres (GET /api/account/summary). Distances et dénivelés en mètres.
public struct AccountSummary: Decodable, Equatable, Sendable {
    public struct Hikes: Decodable, Equatable, Sendable {
        public let `public`: Int
        public let `private`: Int
        public let distance: Double
        public let ascent: Double
    }
    /// Mois d'inscription, « AAAA-MM ».
    public let since: String
    public let hikes: Hikes
    public let bivouacs: Int
    public let pois: Int
    public let pending: Int
    public let favorites: Int
    public let reviews: Int
}

/// Règles du compte (T-15), vérifiées avant l'envoi ; le serveur a le dernier mot.
public enum AccountRules {
    public static func isValidLogin(_ login: String) -> Bool { login.wholeMatch(of: /[A-Za-z0-9_-]{3,30}/) != nil }
    public static func isValidPassword(_ password: String) -> Bool { (8...200).contains(password.utf16.count) }
    public static func isValidEmail(_ email: String) -> Bool {
        email.utf16.count <= 254 && email.wholeMatch(of: /[^\s@]+@[^\s@]+\.[^\s@]+/) != nil
    }
}
