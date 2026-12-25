import SwiftUI
import TraceoKit

/// « Mes enregistrements » : mes randonnées, mes bivouacs et POI, mes favoris. Toucher un élément l'ouvre
/// sur la carte ; sur iPad, un aperçu d'abord, à côté de la liste.
struct RecordsScreen: View {
    let model: RecordsModel
    let map: MapModel
    let importer: GPXImporter
    let showMap: () -> Void
    @Environment(\.horizontalSizeClass) private var width
    @State private var choice: RecordItem?
    private let listWidth = 380.0

    var body: some View {
        if width == .regular {
            NavigationSplitView(columnVisibility: .constant(.all)) {
                RecordsList(model: model, map: map, importer: importer, choice: choice, showMap: showMap) { choice = $0 }
                    .toolbar(removing: .sidebarToggle)
                    .navigationSplitViewColumnWidth(listWidth)
            } detail: {
                if let choice {
                    RecordPreview(item: choice) { open(choice) }.id(choice.id)
                } else {
                    ContentUnavailableView("Aperçu", systemImage: "bookmark", description: Text("Choisissez un élément de la liste."))
                }
            }
            .navigationSplitViewStyle(.balanced)
            // En portrait, la colonne s'arrête sous la barre d'onglets : son fond continue derrière.
            .background(alignment: .leading) { Color(uiColor: .secondarySystemBackground).frame(width: listWidth).ignoresSafeArea() }
        } else {
            NavigationStack { RecordsList(model: model, map: map, importer: importer, choice: nil, showMap: showMap, choose: open) }
        }
    }

    private func open(_ item: RecordItem) {
        map.open(item)
        showMap()
    }
}

/// Une ligne de la page.
enum RecordItem: Identifiable, Equatable {
    case hike(HikeSummary, isMine: Bool)
    /// `hikeCount` : mes randonnées qui utilisent ce bivouac ; `nil` pour un POI ou un favori.
    case place(Place, isMine: Bool, hikeCount: Int?)

    /// Contenu public : « mien » si j'en suis l'auteur.
    init(_ item: PublicItem, userID: String?) {
        self = switch item {
        case .hike(let hike): .hike(hike, isMine: hike.isMine)
        case .place(let place): .place(place, isMine: place.creatorID != nil && place.creatorID == userID, hikeCount: nil)
        }
    }

    var id: String {
        switch self {
        case .hike(let hike, _): "h\(hike.id)"
        case .place(let place, _, _): "p\(place.id)"
        }
    }
    var title: String {
        switch self {
        case .hike(let hike, _): hike.title
        case .place(let place, _, _): place.displayName
        }
    }
    var shared: SharedItem {
        switch self {
        case .hike(let hike, _): .hike(hike.id)
        case .place(let place, _, _): .place(place)
        }
    }
    var kind: Place.Kind? { if case .place(let place, _, _) = self { place.kind } else { nil } }
}

@Observable final class RecordsModel {
    enum Section: String, CaseIterable {
        case hikes, places, offline, favorites

        var label: LocalizedStringKey {
            switch self {
            case .hikes: "Randonnées"
            case .places: "Points"
            case .offline: "Hors ligne"
            case .favorites: "Favoris"
            }
        }
    }
    struct Content { var items: [RecordItem]; var isTruncated = false }

    var section = Section.hikes
    var search = ""
    var kind: Place.Kind?
    var sort: HikeSort { didSet { UserDefaults.standard.set(sort.rawValue, forKey: "records.sort") } }
    private(set) var content: [Section: Content] = [:]
    private(set) var problem: String?
    @ObservationIgnored private let session: Session

    init(session: Session) {
        self.session = session
        sort = UserDefaults.standard.string(forKey: "records.sort").flatMap(HikeSort.init) ?? .updated
    }

    /// Éléments de l'onglet, filtrés sans tenir compte des accents ni des majuscules.
    var shown: [RecordItem] {
        let text = search.trimmingCharacters(in: .whitespaces)
        return (content[section]?.items ?? []).filter { item in
            (section != .places || kind == nil || item.kind == kind)
                && (text.isEmpty || item.title.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil)
        }
    }
    var isEmpty: Bool { content[section]?.items.isEmpty ?? false }
    var isLoaded: Bool { content[section] != nil }

    /// Une panne garde ce qui est déjà affiché.
    func load() async {
        let (section, sort) = (section, sort)
        do {
            let answer: Content = switch section {
            case .hikes: Content(items: try await session.guarded { try await $0.myHikes(sortedBy: sort) }.map { .hike($0, isMine: true) })
            case .places: try await myPlaces()
            case .offline: Content(items: []) // tenu par OfflineLibrary
            case .favorites: Content(items: try await session.guarded { try await $0.favorites() }.map { RecordItem($0, userID: nil) })
            }
            guard !Task.isCancelled else { return }
            content[section] = answer
            if section == self.section { problem = nil }
        } catch {
            if !Task.isCancelled, section == self.section { problem = message(for: error) }
        }
    }

    func delete(_ hike: HikeSummary, on map: MapModel) async {
        do {
            try await map.delete(hike.id)
            content[.hikes]?.items.removeAll { $0.id == "h\(hike.id)" }
        } catch {
            problem = message(for: error)
        }
    }

    func removeFavorite(_ item: RecordItem) async {
        do {
            try await session.guarded { try await $0.setFavorite(false, item.shared) }
            content[.favorites]?.items.removeAll { $0.id == item.id }
        } catch {
            problem = message(for: error)
        }
    }

    private func myPlaces() async throws -> Content {
        let answer = try await session.guarded { try await $0.myPlaces() }
        return Content(items: answer.items.map { .place($0.place, isMine: true, hikeCount: $0.place.kind == .bivouac ? $0.hikeCount : nil) }, isTruncated: answer.isTruncated)
    }
}

private struct RecordsList: View {
    @Bindable var model: RecordsModel
    let map: MapModel
    let importer: GPXImporter
    let choice: RecordItem?
    let showMap: () -> Void
    let choose: (RecordItem) -> Void
    @Environment(Session.self) private var session
    @Environment(OfflineLibrary.self) private var offline
    @State private var offlineRequest: OfflineRequest?
    @State private var offlineRemoved: OfflineLibrary.Entry?
    @State private var exported: HikeSummary?
    @State private var isCreationShown = false
    @State private var deleted: HikeSummary?
    @State private var published: Publishing?
    @State private var unpublished: Publishing?

    var body: some View {
        List {
            Section {
                Picker("Afficher", selection: $model.section) {
                    ForEach(RecordsModel.Section.allCases, id: \.self) { Text($0.label) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if let problem = model.problem {
                Section {
                    Label(problem, systemImage: "wifi.slash")
                    Button("Réessayer") { Task { await model.load() } }
                }
            }
            if model.section == .offline {
                OfflineSections(library: offline, search: model.search, open: openSaved, request: $offlineRequest, removed: $offlineRemoved)
            } else {
                Section {
                    ForEach(model.shown) { item in row(item) }
                } footer: {
                    if model.content[model.section]?.isTruncated == true { Text("Seuls les plus récents sont affichés.") }
                }
            }
        }
        .offlineActions(library: offline, request: $offlineRequest, removed: $offlineRemoved)
        .listSectionSpacing(.compact)
        .contentMargins(.top, 8, for: .scrollContent)
        .overlay { emptiness }
        .navigationTitle("Mes enregistrements")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Chercher par nom"))
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                options
                if model.section == .places {
                    Menu("Créer", systemImage: "plus") { PlaceCreationButtons(model: map, onStart: showMap) }
                } else if model.section == .hikes {
                    Menu("Créer", systemImage: "plus") {
                        Button("Nouvelle randonnée", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { isCreationShown = true }
                        Button("Importer un GPX", systemImage: "square.and.arrow.down") { importer.pick() }
                    }
                }
            }
        }
        .refreshable { await load() }
        // À chaque arrivée sur la page, et à chaque changement d'onglet ou de tri.
        .task(id: "\(model.section) \(model.sort)") { await load() }
        .sheet(isPresented: $isCreationShown) { HelpFirst(topic: .hike) { HikeDetailsSheet(model: map, onCreated: showMap) } }
        .confirmationDialog("Supprimer la randonnée « \(deleted?.title ?? "") » ?", isPresented: Binding { deleted != nil } set: { if !$0 { deleted = nil } }, titleVisibility: .visible, presenting: deleted) { hike in
            Button("Supprimer définitivement", role: .destructive) { Task { await model.delete(hike, on: map) } }
        } message: { _ in
            Text("Ses bivouacs sont conservés.")
        }
        .modifier(PublishingActions(published: $published, unpublished: $unpublished, model: map) { Task { await model.load() } })
        .sheet(item: $exported) { GPXExportSheet(id: $0.id, title: $0.title, stages: []) }
    }

    private func load() async {
        if model.section == .offline { await offline.check() } else { await model.load() }
    }

    /// En ligne, elle s'ouvre comme une autre ; sinon, la toucher la suit (C-21).
    private func openSaved(_ entry: OfflineLibrary.Entry) {
        if session.connection.isOnline { map.open(entry) } else { Task { await map.follow(entry.pack) } }
        showMap()
    }

    @ViewBuilder private var options: some View {
        switch model.section {
        case .hikes:
            Menu {
                Picker("Trier", selection: $model.sort) {
                    Text("Récentes").tag(HikeSort.updated)
                    Text("Titre").tag(HikeSort.title)
                    Text("Distance").tag(HikeSort.distance)
                }
            } label: { Label("Trier", systemImage: "arrow.up.arrow.down") }
        case .places:
            Menu {
                Picker("Filtrer", selection: $model.kind) {
                    Text("Tout").tag(Place.Kind?.none)
                    ForEach(Place.Kind.allCases, id: \.self) { Label($0.label, systemImage: $0.symbol).tag(Place.Kind?.some($0)) }
                }
            } label: { Label("Filtrer", systemImage: model.kind == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill") }
        case .offline, .favorites: EmptyView()
        }
    }

    private func row(_ item: RecordItem) -> some View {
        Button { choose(item) } label: {
            RecordRow(item: item).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(item.id == choice?.id ? Color.accentColor.opacity(0.18) : nil)
        .accessibilityAddTraits(item.id == choice?.id ? .isSelected : [])
        .contextMenu { publishButton(item); exportButton(item); favoriteButton(item); deleteButton(item) }
        .swipeActions { deleteButton(item).tint(.red); favoriteButton(item, short: true).tint(.orange); exportButton(item).tint(.accentColor) }
    }

    @ViewBuilder private func deleteButton(_ item: RecordItem) -> some View {
        // Pas de rôle « destructif » : la ligne disparaîtrait avant la confirmation.
        if case .hike(let hike, true) = item { Button("Supprimer", systemImage: "trash") { deleted = hike } }
    }

    @ViewBuilder private func publishButton(_ item: RecordItem) -> some View {
        if case .hike(let hike, true) = item {
            let publishing = Publishing(id: hike.id, title: hike.title, description: nil, isMine: true)
            if hike.isPublic {
                ShareLink("Partager", item: session.server.link(to: .hike(hike.id)), subject: Text(hike.title), preview: SharePreview(hike.title))
                Button("Rendre privée", systemImage: "lock") { unpublished = publishing }
            } else {
                Button("Publier", systemImage: "globe") { published = publishing }
            }
        }
    }

    /// `short` : une action glissée a la largeur de son texte, qui chasserait la ligne de l'écran.
    @ViewBuilder private func favoriteButton(_ item: RecordItem, short: Bool = false) -> some View {
        if model.section == .favorites {
            Button(short ? "Retirer" : "Retirer de mes favoris", systemImage: "star.slash") { Task { await model.removeFavorite(item) } }
                .accessibilityLabel("Retirer de mes favoris")
        }
    }

    @ViewBuilder private func exportButton(_ item: RecordItem) -> some View {
        if case .hike(let hike, _) = item, hike.stageCount > 0 {
            Button("Exporter en GPX", systemImage: "arrow.down.document") { exported = hike }
        }
    }

    @ViewBuilder private var emptiness: some View {
        if model.section == .offline {
            if offline.entries.isEmpty, offline.pending.list.isEmpty, offline.edits.list.isEmpty {
                ContentUnavailableView("Rien hors ligne", systemImage: "arrow.down.circle", description: Text("Ouvrez une randonnée sur la carte, puis son menu ⋯ : « Rendre disponible hors ligne »."))
            }
        } else if !model.isLoaded {
            if model.problem == nil { ProgressView() }
        } else if model.isEmpty {
            switch model.section {
            case .hikes: ContentUnavailableView("Aucune randonnée", systemImage: "point.topleft.down.to.point.bottomright.curvepath", description: Text("Vos randonnées apparaîtront ici."))
            case .offline: EmptyView()
            case .places: ContentUnavailableView("Aucun bivouac ni POI", systemImage: "tent", description: Text("Ceux que vous créez apparaîtront ici."))
            case .favorites: ContentUnavailableView("Aucun favori", systemImage: "star", description: Text("Les randonnées, bivouacs et POI d'autres personnes que vous gardez en favoris apparaîtront ici."))
            }
        } else if model.shown.isEmpty {
            ContentUnavailableView("Aucun résultat", systemImage: "magnifyingglass")
        }
    }
}

struct RecordRow: View {
    /// Mes enregistrements ; contenu public de tous ; ou d'une seule personne, déjà nommée.
    enum Style { case records, community, profile }
    let item: RecordItem
    var style = Style.records

    var body: some View {
        switch item {
        case .hike(let hike, let isMine):
            VStack(alignment: .leading, spacing: 2) {
                Text(hike.title).font(.headline)
                Text(Figures.line(distance: hike.distance, ascent: hike.ascent, stageCount: hike.stageCount)).font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    if style == .records, isMine {
                        Text(hike.isPublic ? "publique" : "privée")
                        if let date = hike.updatedAt.map(Figures.date) { Text(verbatim: "·"); Text("modifiée le \(date)") }
                    } else if style != .profile {
                        Text(Figures.byline(isMine: isMine, hike.author))
                    }
                    RatingBadge(summary: hike.reviews)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        case .place(let place, let isMine, let hikeCount):
            HStack(spacing: 12) {
                Image(uiImage: MarkerArt.image(for: [.place(place)])).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.displayName).font(.headline)
                    HStack(spacing: 8) {
                        Text(details(place, isMine: isMine, hikeCount: hikeCount))
                        RatingBadge(summary: place.reviews)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func details(_ place: Place, isMine: Bool, hikeCount: Int?) -> String {
        var parts = [place.kind.label]
        if style != .records {
            // La recherche ne donne pas le créateur d'un point.
            return (parts + [place.elevation.map(Figures.meters)].compactMap(\.self)).joined(separator: " · ")
        }
        if !isMine { parts.append(Figures.byline(isMine: false, place.creator)) }
        if place.isPending { parts.append(String(localized: "Pas encore public")) }
        if let hikeCount {
            parts.append(hikeCount == 0 ? String(localized: "dans aucune de mes randonnées") : String(localized: "dans \(hikeCount) de mes randonnées"))
        }
        return parts.joined(separator: " · ")
    }
}

/// Aperçu de l'iPad, sans carte.
struct RecordPreview: View {
    let item: RecordItem
    let open: () -> Void
    @Environment(Session.self) private var session
    @State private var focus: HikeFocus?
    @State private var place: PlaceFocus?
    @State private var problem: String?
    @State private var isExportShown = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch item {
                case .hike:
                    if let focus { hike(focus) }
                    else if let problem {
                        Text(problem).foregroundStyle(.secondary)
                        Button("Réessayer") { Task { await load() } }
                    } else { ProgressView().frame(maxWidth: .infinity) }
                case .place:
                    RecordRow(item: item)
                    if let place { PlaceDetails(focus: place) }
                }
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if focus?.opened.stages.isEmpty == false {
                ToolbarItem { Button("Exporter en GPX", systemImage: "arrow.down.document") { isExportShown = true } }
            }
            if let focus, focus.opened.hike.isPublic {
                if !focus.opened.hike.isMine {
                    ToolbarItem { FavoriteButton(item: item.shared, isOn: Bindable(focus).isFavorite) }
                }
                ToolbarItem { ShareLink("Partager", item: session.server.link(to: item.shared), subject: Text(item.title), preview: SharePreview(item.title)) }
            }
            ToolbarItem(placement: .primaryAction) { Button("Ouvrir sur la carte", systemImage: "map", action: open) }
        }
        .task { await load() }
        .modifier(PlaceActions(focus: place))
        .sheet(isPresented: $isExportShown) {
            if let opened = focus?.opened { GPXExportSheet(id: opened.hike.id, title: opened.hike.title, stages: opened.stages) }
        }
    }

    @ViewBuilder private func hike(_ focus: HikeFocus) -> some View {
        HikeIntroduction(hike: focus.opened.hike, reviews: focus.reviews.summary)
        if !focus.opened.stages.isEmpty {
            StatsRow(stats: focus.opened.stats)
            ProfileChart(focus: focus).frame(height: 200)
        }
        StageList(focus: focus)
        if focus.opened.hike.isPublic { ReviewSection(model: focus.reviews) }
    }

    private func load() async {
        if case .place(let chosen, _, _) = item, place == nil {
            let focus = PlaceFocus(chosen, session: session)
            place = focus
            await focus.load()
        }
        guard case .hike(let hike, _) = item, focus == nil else { return }
        problem = nil
        do {
            focus = HikeFocus(try await session.guarded { try await $0.openHike(hike.id) })
        } catch {
            if !Task.isCancelled { problem = message(for: error) }
        }
    }
}
