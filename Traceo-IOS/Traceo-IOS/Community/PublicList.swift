import Observation
import SwiftUI
import TraceoKit

/// Résultats du contenu public, page après page : recherche et profils.
@Observable final class PublicPager {
    private(set) var items: [PublicItem] = []
    private(set) var hasMore = false
    private(set) var isLoaded = false
    private(set) var problem: String?
    @ObservationIgnored private var page = 0
    @ObservationIgnored private var query: AnyHashable?
    @ObservationIgnored private var fetch: (Int) async throws -> PublicPage = { _ in throw CancellationError() }
    @ObservationIgnored private var request = 0

    /// `query` : ce qui est demandé ; les résultats d'une autre demande sont effacés aussitôt.
    func load(_ query: AnyHashable, fetch: @escaping (Int) async throws -> PublicPage) async {
        if self.query != query { clear() }
        (self.query, self.fetch) = (query, fetch)
        await load(page: 1)
    }

    func loadMore() async { await load(page: page + 1) }

    /// Rien à montrer : filtre à corriger, par exemple.
    func clear() {
        request += 1
        (items, hasMore, isLoaded, problem, query) = ([], false, false, nil, nil)
    }

    fileprivate func load(page wanted: Int) async {
        request += 1
        let current = request
        problem = nil
        do {
            let answer = try await fetch(wanted)
            guard current == request, !Task.isCancelled else { return }
            // La liste a pu bouger entre deux pages : aucun élément en double.
            let known = Set(wanted == 1 ? [] : items.map(\.id))
            items = (wanted == 1 ? [] : items) + answer.items.filter { !known.contains($0.id) }
            (page, hasMore, isLoaded) = (wanted, answer.hasMore, true)
        } catch {
            if current == request, !Task.isCancelled { problem = message(for: error) }
        }
    }
}

/// Lignes d'un `PublicPager`, à placer dans une `List`.
struct PublicRows: View {
    let pager: PublicPager
    let style: RecordRow.Style
    var chosen: RecordItem?
    let empty: LocalizedStringKey
    let choose: (RecordItem) -> Void
    @Environment(Session.self) private var session

    var body: some View {
        if !pager.items.isEmpty {
            Section {
                ForEach(pager.items) { item in
                    let item = RecordItem(item, userID: session.user?.id)
                    Button { choose(item) } label: {
                        RecordRow(item: item, style: style).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(item.id == chosen?.id ? Color.accentColor.opacity(0.18) : nil)
                    .accessibilityAddTraits(item.id == chosen?.id ? .isSelected : [])
                }
                if pager.hasMore, pager.problem == nil {
                    // La suite arrive en faisant défiler.
                    ProgressView().frame(maxWidth: .infinity).id(pager.items.count).task { await pager.loadMore() }
                }
            }
        }
        if let problem = pager.problem {
            Section {
                Label(problem, systemImage: "exclamationmark.triangle")
                Button("Réessayer") { Task { if pager.items.isEmpty { await pager.retry() } else { await pager.loadMore() } } }
            }
        } else if !pager.isLoaded {
            Section { ProgressView().frame(maxWidth: .infinity) }
        } else if pager.items.isEmpty {
            Section { Text(empty).foregroundStyle(.secondary) }
        }
    }
}

extension PublicPager {
    func retry() async { await load(page: 1) }
}
