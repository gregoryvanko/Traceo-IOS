import Network
import Observation

/// Traceo répond-il ? (C-15) Une panne du serveur compte comme une absence de réseau.
@Observable final class Connection {
    private(set) var isOnline = true
    @ObservationIgnored var probe: () async -> Bool = { true }
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var checking: Task<Void, Never>?
    private static let retryDelay = Duration.seconds(10)

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let hasNetwork = path.status == .satisfied
            Task { @MainActor in
                if !hasNetwork { self?.isOnline = false }
                if self?.isOnline == false { self?.check() }
            }
        }
        monitor.start(queue: .main)
    }

    /// Une réponse est arrivée.
    func answered() {
        if !isOnline { isOnline = true }
    }

    /// Un appel est resté sans réponse, ou le réseau change : on demande, puis à nouveau jusqu'à la réponse.
    func check() {
        guard checking == nil else { return }
        checking = Task { [weak self] in
            while let probe = self?.probe {
                let isAnswering = await probe()
                if self?.isOnline != isAnswering { self?.isOnline = isAnswering }
                if isAnswering { break }
                try? await Task.sleep(for: Self.retryDelay)
            }
            self?.checking = nil
        }
    }

    /// Au lancement, l'appel de la session a déjà échoué.
    func lost() {
        isOnline = false
        check()
    }
}
