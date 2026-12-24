import SwiftUI
import TraceoKit

/// La carte et ce qui flotte dessus : recherche, « Sur la carte », fonds, position, élément choisi.
struct MapScreen: View {
    let model: MapModel
    @Environment(\.horizontalSizeClass) private var width
    @State private var isListShown = false

    private static let panelWidth = 340.0
    /// Laisse visible le lien « Mentions légales » de MapKit, en bas à gauche.
    private static let legalLinkHeight = 26.0
    private var isWide: Bool { width == .regular }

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
    }

    /// Ce que la carte centre doit tomber dans sa partie visible.
    private var covered: EdgeInsets {
        EdgeInsets(top: 60, leading: isWide && isListShown ? Self.panelWidth + 16 : 0, bottom: 40, trailing: 0)
    }

    private var controls: some View {
        HStack(alignment: .top, spacing: 0) {
            if isWide, isListShown {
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
                    if !(isWide && isListShown) { listButton }
                    PlaceSearch(model: model).frame(maxWidth: 420)
                    Spacer(minLength: 0)
                }
                messages
                Spacer(minLength: 0)
                HStack {
                    Spacer()
                    mapButtons
                }
                if let selection = model.selection {
                    SelectionCard(selection: selection, model: model)
                        .frame(maxWidth: 460)
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { model.cardHeight = $0 }
                }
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

/// Élément choisi sur la carte. Les fiches complètes arrivent aux lots 3 (randonnées) et 5 (bivouacs et POI).
private struct SelectionCard: View {
    let selection: MapSelection
    let model: MapModel

    var body: some View {
        HStack(spacing: 12) {
            Group {
                switch selection {
                case .hike(let hike, _): HikeRow(hike: hike)
                case .place(let place): PlaceRow(place: place, isMine: model.isMine(place), showsElevation: true)
                }
            }
            .accessibilityElement(children: .combine)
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
