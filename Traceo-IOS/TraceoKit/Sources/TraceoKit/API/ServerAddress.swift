import Foundation

/// Adresse d'un serveur Traceo, telle que l'utilisateur la tape.
public struct ServerAddress: Hashable, Sendable {
    public enum Problem: Error, Equatable {
        case invalid
        /// HTTP n'est accepté que vers cette machine : le mot de passe circulerait en clair.
        case insecure
    }

    /// Origine seule, sans « / » final : https://traceo.vanko.be
    public let url: URL

    public static let standard = try! ServerAddress("traceo.vanko.be")

    public init(_ text: String) throws(Problem) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { throw .invalid }
        let isLocal = Self.isLocal(host: URLComponents(string: typed.contains("://") ? typed : "https://\(typed)")?.host)
        let full = typed.contains("://") ? typed : "\(isLocal ? "http" : "https")://\(typed)"
        guard var parts = URLComponents(string: full), let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/",
              isLocal || host.contains(".")
        else { throw .invalid }
        parts.scheme = parts.scheme?.lowercased()
        switch parts.scheme {
        case "https": if parts.port == 443 { parts.port = nil }
        case "http":
            guard isLocal else { throw .insecure }
            if parts.port == 80 { parts.port = nil }
        default: throw .invalid
        }
        parts.host = host
        parts.path = ""
        guard let url = parts.url else { throw .invalid }
        self.url = url
    }

    /// Forme courte, comme on la tape : sans « https:// ».
    public var display: String {
        let text = url.absoluteString
        return url.scheme == "https" ? String(text.dropFirst("https://".count)) : text
    }

    private static func isLocal(host: String?) -> Bool {
        ["localhost", "127.0.0.1"].contains(host?.lowercased())
    }

    public enum LegalText: String, Sendable { case terms, privacy }

    /// Texte juridique publié par ce serveur.
    public func page(_ text: LegalText, language: String) -> URL {
        url.appending(path: "legal/\(text.rawValue).\(language == "en" ? "en" : "fr").html")
    }
}
