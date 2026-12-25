import Observation
import TraceoKit
import UIKit

/// Randonnées gardées sur l'appareil et points en attente d'envoi (C-01 à C-07, C-19, C-24).
@Observable final class OfflineLibrary {
    enum Failure: Error { case space, network, map, other }

    /// Une randonnée peut avoir deux copies : la complète, et sa mise à jour inachevée.
    struct Entry: Identifiable {
        let packs: [OfflinePack]
        /// Copie à ouvrir : la complète, sinon l'inachevée (sa carte a des trous).
        var pack: OfflinePack { packs.first { $0.status == .ready } ?? packs[0] }
        var id: String { pack.hikeID }
        var bytes: Int { packs.reduce(0) { $0 + $1.bytes } }
        var isPartial: Bool { packs.contains { $0.status == .partial } }
        var needsDownload: Bool { isPartial || pack.isChanged }
    }

    private(set) var entries: [Entry] = []
    let pending: PendingPlaces
    /// Fiches de points déjà sur le serveur, modifiées sans réseau.
    let edits: PendingEdits
    /// Traces que le serveur n'a pas encore reçues.
    let drafts: TrackDrafts
    @ObservationIgnored let store = OfflineStore.standard()
    /// Randonnée suivie en ce moment : elle n'est pas effacée sous les yeux.
    @ObservationIgnored var isFollowed: (String) -> Bool = { _ in false }
    @ObservationIgnored var onMessage: (String) -> Void = { _ in }
    @ObservationIgnored private let session: Session
    @ObservationIgnored private let userID: String
    @ObservationIgnored private let network: URLSession

    init(session: Session, userID: String, network: URLSession) {
        (self.session, self.userID, self.network) = (session, userID, network)
        drafts = TrackDrafts(root: .applicationSupportDirectory.appending(path: "track-drafts", directoryHint: .isDirectory), userID: userID)
        pending = PendingPlaces(file: .applicationSupportDirectory.appending(path: "pending-places.json"), service: .init { fields, point, key in
            let answer = try await session.guarded { try await $0.createPlace(fields, at: point, key: key) }
            return (answer.sheet, answer.isKnown)
        } update: { sheet, fields, point in
            var sheet = sheet
            if fields.differs(from: sheet.fields) { sheet = try await session.guarded { [sheet] in try await $0.updatePlace(sheet, to: fields) } }
            if sheet.place.coordinate != point { sheet = try await session.guarded { [sheet] in try await $0.movePlace(sheet.place, to: point) } }
            return sheet
        }) { session.connection.isOnline }
        pending.userID = userID
        edits = PendingEdits(file: .applicationSupportDirectory.appending(path: "pending-edits.json"), service: .init { kind, id in
            try await session.guarded { try await $0.openPlace(kind, id) }
        } update: { sheet, fields in
            try await session.guarded { try await $0.updatePlace(sheet, to: fields) }
        } propose: { sheet, fields, comment in
            _ = try await session.guarded { try await $0.propose(.edit(fields, from: sheet.fields), on: sheet.place, comment: comment) }
        }) { session.connection.isOnline }
        edits.userID = userID
    }

    /// Traceo répond : tout ce qui attend part, les nouveaux points d'abord.
    func sync() async {
        await pending.sync()
        await edits.sync()
    }

    // MARK: Copies

    /// Relit et contrôle les copies ; celles d'un autre compte ne restent pas sur l'appareil (C-05).
    func load() async {
        let (store, userID) = (store, userID)
        let packs = await Task.detached {
            let all = store.packs()
            for other in all where other.userID != userID { store.delete(other.key) }
            return all.filter { $0.userID == userID }
        }.value
        entries = Dictionary(grouping: packs, by: \.hikeID).values.map(Entry.init).sorted {
            ($0.pack.savedAt ?? .distantFuture, $0.id) > ($1.pack.savedAt ?? .distantFuture, $1.id)
        }
    }

    func entry(_ hikeID: String) -> Entry? { entries.first { $0.id == hikeID } }

    func remove(_ hikeID: String) async {
        let removed = entry(hikeID)?.packs ?? []
        entries.removeAll { $0.id == hikeID }
        let store = store
        await Task.detached { for pack in removed { store.delete(pack.key) } }.value
    }

    /// Déconnexion : tout ce qui appartient au compte quitte l'appareil.
    func clear() async {
        entries = []
        pending.clear()
        edits.clear()
        drafts.removeAll()
        let store = store
        await Task.detached { store.deleteAll() }.value
    }

    /// Randonnées modifiées, ou plus lisibles (C-06). Seule une réponse claire du serveur efface : ni une coupure,
    /// ni une panne, ni une session expirée.
    func check() async {
        await load()
        let ids = entries.map(\.id)
        guard !ids.isEmpty, session.connection.isOnline else { return }
        for start in stride(from: 0, to: ids.count, by: 100) {
            let part = Array(ids[start..<min(start + 100, ids.count)])
            guard let answer = try? await session.guarded({ try await $0.offlineStatuses(part) }) else { break }
            for status in answer {
                guard let entry = entry(status.id) else { continue }
                if !status.isAvailable, !isFollowed(status.id) {
                    await remove(status.id)
                    onMessage(String(localized: "« \(entry.pack.title) » n'est plus publique ou a été supprimée : elle a été effacée de l'appareil."))
                } else {
                    if !status.isAvailable, !entry.pack.isGone {
                        onMessage(String(localized: "« \(entry.pack.title) » n'est plus publique ou a été supprimée. Elle sera effacée de l'appareil quand vous la fermerez."))
                    }
                    for pack in entry.packs { store.mark(pack, status) }
                }
            }
        }
        await load()
    }

    /// Point créé ou modifié pendant un suivi : la copie de la randonnée le garde.
    func keep(_ sheet: PlaceSheet, forHike id: String?) async {
        guard let entry = id.flatMap(entry) else { return }
        for pack in entry.packs { store.add(sheet, to: pack) }
        await load()
    }

    /// Point supprimé pendant un suivi.
    func forget(place placeID: String, forHike id: String?) async {
        guard let entry = id.flatMap(entry) else { return }
        for pack in entry.packs { store.remove(place: placeID, from: pack) }
        await load()
    }

    func plan(_ pack: OfflinePack) async -> (plan: OfflinePlan, places: [PlaceSheet])? {
        let store = store
        return await Task.detached { store.plan(pack).map { ($0, store.places(pack, $0)) } }.value
    }

    func photo(_ id: String, _ size: PlacePhoto.Size) async -> Data? {
        let store = store
        return await Task.detached { store.photo(id, size) }.value
    }

    // MARK: Téléchargement (C-04)

    func summary(_ hikeID: String) async throws -> OfflineSummary { try await session.guarded { try await $0.offlineSummary(ofHike: hikeID) } }

    func download(_ hikeID: String, estimate: Int, withPhotos: Bool, onProgress: @escaping @MainActor @Sendable (Double) -> Void) async throws -> OfflineDownload.Outcome {
        let free = try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let free, free < Int64(estimate) + 50_000_000 { throw Failure.space }
        // L'écran éteint, iOS suspend le téléchargement ; quelques secondes en arrière-plan le laissent finir un fichier.
        UIApplication.shared.isIdleTimerDisabled = true
        let background = UIApplication.shared.beginBackgroundTask()
        defer {
            UIApplication.shared.isIdleTimerDisabled = false
            UIApplication.shared.endBackgroundTask(background)
        }
        do {
            let plan = try await session.guarded { try await $0.offlinePlan(ofHike: hikeID) }
            let api = session.api, fetch = VectorTileSource.fetch(with: network)
            let source = try await session.guarded { try await $0.vectorTilesURL() }
            let template: String
            do { template = try await VectorTileSource.template(from: source, fetch: fetch) } catch { throw OfflineDownload.Problem.map }
            let download = OfflineDownload(store: store, userID: userID, template: template, withPhotos: withPhotos, fetchTile: fetch) { try await api.photo($1, of: $0, size: $2) }
            let outcome = try await download.run(plan: plan) { done, total in
                Task { @MainActor in onProgress(total == 0 ? 1 : Double(done) / Double(total)) }
            }
            await load()
            if outcome == .ready, entry(hikeID)?.pack.status != .ready { throw Failure.other }
            return outcome
        } catch {
            await load()
            try Task.checkCancellation()
            if (error as? CocoaError)?.code == .fileWriteOutOfSpace { throw Failure.space }
            if let error = error as? APIError, error != .network { throw error }
            // Le serveur ne répond plus non plus : c'est le réseau, pas le service de cartes.
            if (try? await session.api.health()) == nil {
                session.connection.lost()
                throw Failure.network
            }
            throw error as? OfflineDownload.Problem == .map ? Failure.map : .other
        }
    }
}
