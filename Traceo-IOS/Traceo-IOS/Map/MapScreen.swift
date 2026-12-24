import SwiftUI
import TraceoKit

/// La carte et ce qui flotte dessus : recherche, « Sur la carte », fonds, position, élément choisi.
struct MapScreen: View {
    let model: MapModel
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height
    @State private var isListShown = false
    @State private var cardLevel = HikeCard.Level.figures
    @State private var screenHeight = 700.0

    private static let panelWidth = 340.0
    /// Laisse visible le lien « Mentions légales » de MapKit, en bas à gauche.
    private static let legalLinkHeight = 26.0
    /// iPad, et iPhone en paysage : la carte garde toute la hauteur, à côté d'un panneau.
    private var isWide: Bool { width == .regular || height == .compact }
    /// Une randonnée ouverte prend la place de la liste, qui revient quand on la ferme.
    private var panelHike: SelectedHike? { isWide ? model.selection?.hike : nil }
    private var hasPanel: Bool { isWide && (isListShown || panelHike != nil) }

    var body: some View {
        MapView(model: model)
            .ignoresSafeArea()
            .overlay { controls }
            .sheet(isPresented: Binding { isListShown && !isWide } set: { if !$0 { isListShown = false } }) {
                OnMapList(model: model, isPresented: $isListShown, closesOnChoice: true)
                    .presentationDetents([.medium, .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
            .onChange(of: covered, initial: true) { model.covered = covered }
            // Rotation : la randonnée ouverte ne doit pas se retrouver sous sa fiche. La carte n'a sa taille
            // définitive qu'à la fin du mouvement.
            .onChange(of: isWide) {
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    model.frameFocus()
                }
            }
            .onChange(of: model.selection?.hikeID) { cardLevel = .figures }
    }

    /// Ce que la carte centre doit tomber dans sa partie visible.
    private var covered: EdgeInsets {
        EdgeInsets(top: 60, leading: hasPanel ? Self.panelWidth + 16 : 0, bottom: 52, trailing: 0)
    }

    private var controls: some View {
        HStack(alignment: .top, spacing: 0) {
            if let hike = panelHike {
                HikeCard(hike: hike, model: model)
                    .frame(width: Self.panelWidth)
                    .padding([.leading, .top], 12)
                    .padding(.bottom, Self.legalLinkHeight)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            } else if isWide, isListShown {
                OnMapList(model: model, isPresented: $isListShown, closesOnChoice: false)
                    .frame(width: Self.panelWidth)
                    .clipShape(.rect(cornerRadius: 24))
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
                    .padding([.leading, .top], 12)
                    .padding(.bottom, Self.legalLinkHeight)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    if !hasPanel { listButton }
                    PlaceSearch(model: model).frame(maxWidth: 420)
                    Spacer(minLength: 0)
                }
                messages
                Spacer(minLength: 0)
                HStack {
                    Spacer()
                    mapButtons
                }
                bottomCard
                Text(model.background.attribution)
                    .font(.caption2)
                    .foregroundStyle(.black)
                    .tint(Color(uiColor: .traceoBlue))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.8), in: .rect(cornerRadius: 4))
                    .environment(\.colorScheme, .light)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.bottom, Self.legalLinkHeight)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
        }
        .animation(.snappy, value: isListShown)
        .animation(.snappy, value: panelHike?.id)
        .onGeometryChange(for: Double.self) { $0.size.height } action: { screenHeight = $0 }
    }

    /// Randonnée ouverte (iPhone), bivouac ou POI choisi.
    private var bottomCard: some View {
        Group {
            switch model.selection {
            case .hike(let hike) where !isWide:
                HikeCard(hike: hike, model: model, level: $cardLevel, maxHeight: min(screenHeight * 0.62, screenHeight - 230))
            case .place(let place): PlaceCard(place: place, model: model)
            default: EmptyView()
            }
        }
        .frame(maxWidth: 460)
        .onGeometryChange(for: Double.self) { $0.size.height } action: { model.cardHeight = $0 }
    }

    private var listButton: some View {
        Button { isListShown.toggle() } label: {
            Image(systemName: model.isFiltered ? "line.3.horizontal.decrease.circle.fill" : "list.bullet")
                .font(.title3)
                .frame(width: 48, height: 48)
                .contentShape(.circle)
        }
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("Sur la carte")
        .accessibilityValue(model.isFiltered ? Text("Filtres actifs") : Text(verbatim: ""))
    }

    @ViewBuilder private var messages: some View {
        if model.isBackgroundFailing {
            Banner(text: String(localized: "Fond de carte indisponible.")) {
                Button("Réessayer") { model.reloadBackground() }.bold()
            }
        }
        if let notice = model.notice {
            Banner(text: notice) {
                Button("Fermer", systemImage: "xmark") { model.notice = nil }.labelStyle(.iconOnly)
            }
        }
    }

    private var mapButtons: some View {
        VStack(spacing: 0) {
            Menu {
                Picker("Fond de carte", selection: Bindable(model).background) {
                    ForEach(MapBackground.allCases, id: \.self) { Text($0.label) }
                }
            } label: {
                Image(systemName: "square.3.layers.3d").frame(width: 48, height: 48).contentShape(.rect)
            }
            .accessibilityLabel("Fond de carte")
            Button { model.locate() } label: {
                Image(systemName: "location").frame(width: 48, height: 48).contentShape(.rect)
            }
            .accessibilityLabel("Centrer sur ma position")
        }
        .font(.title3)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

private struct Banner<Action: View>: View {
    let text: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: 12) {
            Text(text).frame(maxWidth: .infinity, alignment: .leading)
            action
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(in: .rect(cornerRadius: 20))
        .frame(maxWidth: 480, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Bivouac ou POI choisi sur la carte. Sa fiche complète arrive au lot 5.
private struct PlaceCard: View {
    let place: Place
    let model: MapModel

    var body: some View {
        HStack(spacing: 12) {
            PlaceRow(place: place, isMine: model.isMine(place), showsElevation: true)
            Spacer(minLength: 0)
            Button("Fermer", systemImage: "xmark") { model.deselect() }
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 12)
        .glassEffect(in: .rect(cornerRadius: 24))
    }
}
