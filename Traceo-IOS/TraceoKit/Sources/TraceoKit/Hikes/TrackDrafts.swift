import Foundation

/// Trace modifiée que le serveur n'a pas encore reçue : gardée sur l'appareil, pour survivre à la fermeture de l'app.
public struct TrackDraft: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let track: Track

    public init(id: String, title: String, track: Track) { (self.id, self.title, self.track) = (id, title, track) }
}

/// Un fichier par randonnée, dans un dossier par compte. Tout passe dans l'ordre par une même file : un
/// enregistrement réussi n'est jamais suivi du retour d'un brouillon plus ancien.
public final class TrackDrafts: Sendable {
    private let root: URL
    private let folder: URL
    private let queue = DispatchQueue(label: "be.vanko.traceo.drafts")

    public init(root: URL, userID: String) {
        self.root = root
        folder = root.appending(path: Self.safe(userID), directoryHint: .isDirectory)
    }

    private static func safe(_ id: String) -> String { id.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }
    private func file(_ id: String) -> URL { folder.appending(path: "\(Self.safe(id)).json") }

    public func keep(_ draft: TrackDraft) {
        queue.async { [self] in
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let data = try? JSONEncoder().encode(draft) else { return }
            // L'app enregistre aussi écran verrouillé, juste après le passage en arrière-plan.
            #if os(iOS)
            try? data.write(to: file(draft.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try? data.write(to: file(draft.id), options: .atomic)
            #endif
        }
    }

    public func remove(_ id: String) { queue.async { [self] in try? FileManager.default.removeItem(at: file(id)) } }

    /// Déconnexion : ceux de tous les comptes.
    public func removeAll() { queue.async { [self] in try? FileManager.default.removeItem(at: root) } }

    public func draft(of id: String) async -> TrackDraft? {
        await onQueue { [self] in read(file(id)) }
    }

    public func all() async -> [TrackDraft] {
        await onQueue { [self] in
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).compactMap(read)
        }
    }

    private func read(_ file: URL) -> TrackDraft? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(TrackDraft.self, from: $0) } }

    private func onQueue<Result: Sendable>(_ work: @escaping @Sendable () -> Result) async -> Result {
        await withCheckedContinuation { next in queue.async { next.resume(returning: work()) } }
    }
}
