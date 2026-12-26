import SwiftUI
import TraceoKit

/// « Rechercher » : randonnées publiques, bivouacs et POI communautaires (B-10, B-11). À ne pas confondre avec la
/// recherche de lieux de la carte.
struct SearchScreen: View {
    let map: MapModel
    let showMap: () -> Void
    @Environment(\.horizontalSizeClass) private var width
    @State private var pager = PublicPager()
    @State private var criteria = SearchCriteria()
    /// Texte en cours de frappe ; il est cherché à la validation.
    @State private var text = ""
    @State private var isInVisibleArea = false
    @State private var choice: RecordItem?

    var body: some View {
        layout
            // Autour du champ de recherche, sinon la validation n'arrive pas ici.
            .onSubmit(of: .search) { criteria.text = text }
            .onChange(of: text) { if text.isEmpty { criteria.text = "" } }
    }

    @ViewBuilder private var layout: some View {
        if width == .regular {
            NavigationSplitView(columnVisibility: .constant(.all)) {
                list { choice = $0 }
                    .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
                    .toolbar(removing: .sidebarToggle)
                    .navigationSplitViewColumnWidth(380)
            } detail: {
                if let choice {
                    RecordPreview(item: choice) { open(choice) }.id(choice.id)
                } else {
                    ContentUnavailableView("Aperçu", systemImage: "magnifyingglass", description: Text("Choisissez un élément de la liste."))
                }
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack { list(open).searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt) }
        }
    }

    /// Ce qui est vraiment cherché : le nom seulement pour un point.
    private var prompt: Text { criteria.kind == .hikes ? Text("Titre ou description") : Text("Nom") }

    private func list(_ choose: @escaping (RecordItem) -> Void) -> some View {
        SearchList(pager: pager, criteria: $criteria, isInVisibleArea: $isInVisibleArea, choice: width == .regular ? choice : nil, area: { map.visibleArea }, choose: choose)
    }

    private func open(_ item: RecordItem) {
        map.open(item)
        showMap()
    }
}

private struct SearchList: View {
    let pager: PublicPager
    @Binding var criteria: SearchCriteria
    @Binding var isInVisibleArea: Bool
    let choice: RecordItem?
    let area: () -> BoundingBox?
    let choose: (RecordItem) -> Void
    @Environment(Session.self) private var session
    @State private var areFiltersShown = false
    @State private var problem: HikeRanges.Problem?
    @FocusState private var field: String?

    var body: some View {
        List {
            Section {
                Picker("Chercher", selection: $criteria.kind) {
                    Text("Randonnées").tag(PublicKind.hikes)
                    Text("Bivouacs et POI").tag(PublicKind.places)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section {
                Toggle("Seulement dans la zone visible de la carte", isOn: $isInVisibleArea)
                if criteria.kind == .hikes {
                    DisclosureGroup(isExpanded: $areFiltersShown) { filters } label: {
                        HStack {
                            Text("Filtres")
                            Spacer()
                            if criteria.hasHikeFilters { Text("actif").foregroundStyle(.secondary) }
                        }
                    }
                } else {
                    Picker("Type", selection: $criteria.placeKind) {
                        Text("Tout").tag(Place.Kind?.none)
                        ForEach(Place.Kind.allCases, id: \.self) { Label($0.label, systemImage: $0.symbol).tag(Place.Kind?.some($0)) }
                    }
                }
            }
            if let problem {
                Section { RangeProblemText(problem: problem) }
            } else {
                PublicRows(pager: pager, style: .community, chosen: choice, empty: empty, choose: choose)
            }
        }
        .listSectionSpacing(.compact)
        .contentMargins(.top, 8, for: .scrollContent)
        .navigationTitle("Rechercher")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if field != nil {
                    Spacer()
                    Button("OK") { field = nil }
                }
            }
        }
        .refreshable { await search() }
        // À chaque arrivée sur la page aussi : la zone visible et les contenus ont pu changer.
        .task(id: Request(criteria: criteria, isInVisibleArea: isInVisibleArea)) { await search() }
    }

    private struct Request: Equatable { let criteria: SearchCriteria, isInVisibleArea: Bool }

    @ViewBuilder private var filters: some View {
        RangeFields(title: "Étapes", name: "stages", range: $criteria.ranges.stages, field: $field)
        RangeFields(title: "Distance (km)", name: "distance", range: $criteria.ranges.distance, field: $field)
        RangeFields(title: "D+ (m)", name: "ascent", range: $criteria.ranges.ascent, field: $field)
        Toggle("Avec bivouac", isOn: $criteria.withBivouac)
        Picker("Note moyenne", selection: $criteria.minRating) {
            Text("Toutes").tag(Double?.none)
            ForEach([2, 3, 4, 4.5], id: \.self) { Text("\($0.formatted()) et plus").tag(Double?.some($0)) }
        }
        if criteria.hasHikeFilters { Button("Effacer les filtres") { field = nil; criteria.clearHikeFilters() } }
    }

    /// Sans aucun critère, une liste vide veut dire qu'il n'existe encore aucune randonnée publique.
    private var empty: LocalizedStringKey {
        if criteria.kind == .places { return "Aucun résultat." }
        return criteria == SearchCriteria() && !isInVisibleArea ? "Aucune randonnée publique pour l'instant." : "Aucune randonnée publique ne correspond."
    }

    private func search() async {
        do {
            let parameters = try criteria.parameters(in: isInVisibleArea ? area() : nil)
            problem = nil
            let session = session
            await pager.load(parameters) { page in try await session.guarded { try await $0.search(parameters, page: page) } }
        } catch {
            problem = error
            pager.clear()
        }
    }
}
