import Foundation

public enum VectorTileSourceError: Error {
    case unreadableSource
    case status(Int)
}

/// Tuiles du fond « Randonnée », téléchargées directement de leur source (OpenFreeMap), jamais par le
/// serveur Traceo (`C-22`). L'adresse des tuiles contient la date de leur version : elle est lue dans la
/// description de la source (TileJSON), jamais écrite en dur.
public actor VectorTileSource {
    public typealias Fetch = @Sendable (URL) async throws -> (Data, Int)

    private let sourceURL: @Sendable () async throws -> URL
    private let fetch: Fetch
    /// Tuile gardée sur l'appareil avec une randonnée : elle passe avant la source.
    private let saved: @Sendable (TileID) -> Data?
    private let capacity: Int
    private var template: Task<String, Error>?
    private var loading: [TileID: Task<VectorTile, Error>] = [:]
    private var known: [TileID: VectorTile] = [:]
    private var order: [TileID] = [] // la moins récemment utilisée d'abord

    /// - Parameters:
    ///   - sourceURL: donne l'adresse de la description ; redemandée après un échec.
    ///   - capacity: nombre de tuiles décodées gardées en mémoire.
    public init(sourceURL: @escaping @Sendable () async throws -> URL, capacity: Int = 64, saved: @escaping @Sendable (TileID) -> Data? = { _ in nil }, fetch: @escaping Fetch) {
        self.saved = saved
        self.sourceURL = sourceURL
        self.capacity = capacity
        self.fetch = fetch
    }

    public init(session: URLSession, saved: @escaping @Sendable (TileID) -> Data? = { _ in nil }, sourceURL: @escaping @Sendable () async throws -> URL) {
        self.init(sourceURL: sourceURL, saved: saved, fetch: Self.fetch(with: session))
    }

    public static func fetch(with session: URLSession) -> Fetch {
        { url in
            let (data, response) = try await session.data(from: url)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    /// Une tuile décodée ; vide si la source n'a rien à cet endroit.
    public func tile(_ id: TileID) async throws -> VectorTile {
        if let tile = known[id] {
            touch(id)
            return tile
        }
        if let task = loading[id] { return try await task.value }
        let task = Task { try await load(id) }
        loading[id] = task
        defer { loading[id] = nil }
        let tile = try await task.value
        known[id] = tile
        touch(id)
        while order.count > capacity { known[order.removeFirst()] = nil }
        return tile
    }

    private func touch(_ id: TileID) {
        order.removeAll { $0 == id }
        order.append(id)
    }

    private func load(_ id: TileID) async throws -> VectorTile {
        if let data = await Self.read(id, saved) { return data.isEmpty ? .empty : try await Self.decode(data) }
        guard let url = try await id.url(tileTemplate()) else { throw VectorTileSourceError.unreadableSource }
        let (data, status) = try await fetch(url)
        if status == 404 || status == 204 { return .empty }
        guard status == 200 else { throw VectorTileSourceError.status(status) }
        return try await Self.decode(data)
    }

    @concurrent private static func read(_ id: TileID, _ saved: @Sendable (TileID) -> Data?) async -> Data? { saved(id) }

    @concurrent private static func decode(_ data: Data) async throws -> VectorTile {
        try VectorTile(data: data)
    }

    private func tileTemplate() async throws -> String {
        if let template { return try await template.value }
        let task = Task { [fetch, sourceURL] in try await Self.template(from: sourceURL(), fetch: fetch) }
        template = task
        do {
            return try await task.value
        } catch {
            template = nil // un échec n'est pas gardé : la prochaine tuile réessaie
            throw error
        }
    }

    /// Adresse des tuiles, lue dans la description de la source.
    public static func template(from url: URL, fetch: Fetch) async throws -> String {
        let (data, status) = try await fetch(url)
        guard status == 200 else { throw VectorTileSourceError.status(status) }
        struct Description: Decodable { let tiles: [String] }
        guard let address = try? JSONDecoder().decode(Description.self, from: data).tiles.first,
              ["{z}", "{x}", "{y}"].allSatisfy(address.contains)
        else { throw VectorTileSourceError.unreadableSource }
        return address
    }
}
