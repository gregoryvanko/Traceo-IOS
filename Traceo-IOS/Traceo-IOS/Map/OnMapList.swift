import SwiftUI
import TraceoKit

/// « Sur la carte » : ce qui se trouve dans la zone visible, et des filtres qui valent aussi pour la carte.
struct OnMapList: View {
    let model: MapModel
    @Binding var isPresented: Bool
    /// Sur iPhone, la liste se ferme pour montrer l'élément choisi.
    let closesOnChoice: Bool
    @State private var areRangesShown = false
    @FocusState private var field: String?

    var body: some View {
        if closesOnChoice {
            NavigationStack {
                list
                    .navigationTitle("Sur la carte")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { closeButton } }
            }
        } else {
            // Pas de `NavigationStack` dans le panneau de l'iPad : elle ferait remonter l'écran sous la barre d'onglets.
            VStack(spacing: 0) {
                HStack {
                    Text("Sur la carte").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    closeButton
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .padding(.leading, 20)
                .padding(.trailing, 8)
                .padding(.top, 8)
                list.scrollContentBackground(.hidden).contentMargins(.top, 8, for: .scrollContent)
            }
        }
    }

    private var closeButton: some View {
        Button("Fermer", systemImage: "xmark") { isPresented = false }
    }

    private var list: some View {
        @Bindable var model = model
        return List {
            Section {
                Picker("Afficher", selection: $model.filter) {
                    ForEach(MapFilter.allCases, id: \.self) { Text($0.label) }
                }
                Toggle("Créés par moi", isOn: $model.mineOnly)
                if model.filter.showsHikes {
                    DisclosureGroup(isExpanded: $areRangesShown) {
                        RangeFields(title: "Étapes", name: "stages", range: $model.ranges.stages, field: $field)
                        RangeFields(title: "Distance (km)", name: "distance", range: $model.ranges.distance, field: $field)
                        RangeFields(title: "D+ (m)", name: "ascent", range: $model.ranges.ascent, field: $field)
                        if !model.ranges.isEmpty { Button("Effacer les filtres") { field = nil; model.ranges = HikeRanges() } }
                    } label: {
                        HStack {
                            Text("Filtrer les randonnées")
                            Spacer()
                            if !model.ranges.isEmpty { Text("actif").foregroundStyle(.secondary) }
                        }
                    }
                    if let problem = model.rangeProblem {
                        Text(problem == .inverted ? "Dans un filtre, le minimum dépasse le maximum." : "Un filtre contient une valeur invalide.")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
            }
            content
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("OK") { field = nil }
            }
        }
    }

    @ViewBuilder private var content: some View {
        let hikes = model.shownHikes, places = model.shownPlaces
        if model.isLoadFailing {
            Section {
                Label("Le serveur ne répond pas : la liste peut être incomplète.", systemImage: "wifi.slash")
                Button("Réessayer") { model.reload(after: .zero) }
            }
        }
        if !hikes.isEmpty {
            Section("Randonnées") {
                ForEach(hikes) { hike in
                    row { model.select(hike, framed: true) } label: { HikeRow(hike: hike) }
                }
            }
        }
        if !places.isEmpty {
            Section("Bivouacs et POI") {
                ForEach(places) { place in
                    row { model.select(place, framed: true) } label: { PlaceRow(place: place, isMine: model.isMine(place)) }
                }
            }
        }
        if hikes.isEmpty, places.isEmpty, !model.isLoadFailing {
            Section {
                if !model.isLoaded {
                    ProgressView().frame(maxWidth: .infinity)
                } else if model.isFiltered {
                    Text("Rien ne correspond aux filtres dans cette zone de la carte.").foregroundStyle(.secondary)
                } else {
                    Text("Rien dans cette zone de la carte.").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func row(_ choose: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button {
            if closesOnChoice { isPresented = false }
            choose()
        } label: {
            label().frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Minimum et maximum, facultatifs ; pris en compte en quittant le champ.
private struct RangeFields: View {
    let title: LocalizedStringKey
    let name: String
    @Binding var range: HikeRanges.Range
    let field: FocusState<String?>.Binding

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            input("min", id: "min", $range.min)
            Text(verbatim: "–").accessibilityHidden(true)
            input("max", id: "max", $range.max)
        }
    }

    private func input(_ bound: LocalizedStringKey, id: String, _ value: Binding<Double?>) -> some View {
        TextField(bound, value: value, format: .number)
            .keyboardType(name == "distance" ? .decimalPad : .numberPad)
            .multilineTextAlignment(.trailing)
            .focused(field, equals: "\(name) \(id)")
            .textFieldStyle(.roundedBorder)
            .frame(width: 70)
            .accessibilityLabel(Text("\(Text(title)) \(Text(bound))"))
    }
}

struct HikeRow: View {
    let hike: MapHike

    var body: some View {
        HStack(spacing: 12) {
            Image(uiImage: MarkerArt.image(for: [.hike(hike)])).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(hike.title).font(.headline)
                Text(figures).font(.subheadline).foregroundStyle(.secondary)
                Text(byline(hike.isMine, hike.author)).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var figures: String {
        let km = (hike.distance / 1000).formatted(.number.precision(.fractionLength(0...1)))
        return ["\(km) km", "↑ \(hike.ascent.formatted(.number.precision(.fractionLength(0)))) m", String(localized: "\(hike.stageCount) étapes")].joined(separator: " · ")
    }
}

struct PlaceRow: View {
    let place: Place
    let isMine: Bool
    var showsElevation = false

    var body: some View {
        HStack(spacing: 12) {
            Image(uiImage: MarkerArt.image(for: [.place(place)])).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.displayName).font(.headline)
                Text(details).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        var parts = [place.kind.label]
        if showsElevation, let elevation = place.elevation { parts.append("\(elevation.formatted(.number.precision(.fractionLength(0)))) m") }
        parts.append(byline(isMine, place.creator))
        if place.isPending { parts.append(String(localized: "Pas encore public")) }
        return parts.joined(separator: " · ")
    }
}

private func byline(_ isMine: Bool, _ login: String?) -> String {
    if isMine { return String(localized: "par moi") }
    return login.map { String(localized: "par \($0)") } ?? String(localized: "par un utilisateur supprimé")
}
