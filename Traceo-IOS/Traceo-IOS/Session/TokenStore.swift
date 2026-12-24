import Foundation
import Security
import TraceoKit

/// Jeton de connexion, dans le trousseau, rattaché à son serveur. Il reste sur cet appareil.
struct TokenStore {
    private static let service = "be.vanko.traceo.token"

    private func query(_ server: ServerAddress) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: server.url.absoluteString]
    }

    func token(for server: ServerAddress) -> String? {
        var query = query(server)
        query[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Faux si le trousseau refuse : la connexion vaudra alors jusqu'à la fermeture de l'app.
    @discardableResult func save(_ token: String, for server: ServerAddress) -> Bool {
        remove(for: server)
        var item = query(server)
        item[kSecValueData] = Data(token.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func remove(for server: ServerAddress) { SecItemDelete(query(server) as CFDictionary) }

    /// Le trousseau survit à la suppression de l'app : une nouvelle installation repart sans connexion.
    func removeAll() {
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service] as CFDictionary)
    }
}
