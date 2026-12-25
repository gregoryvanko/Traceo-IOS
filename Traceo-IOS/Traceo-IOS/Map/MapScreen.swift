import SwiftUI
import TraceoKit

/// La carte et ce qui flotte dessus : recherche, « Sur la carte », fonds, position, élément choisi.
struct MapScreen: View {
    let model: MapModel
    let importer: GPXImporter
    /// Onglet affiché : la carte ne cache la barre que pour elle-même.
    let isCurrent: Bool
    /// Celui de l'onglet Compte, à montrer aussi quand la barre est cachée.
    let badge: Text?
    /// Montre les randonnées enregistrées.
    let showSaved: () -> Void
    @Environment(Session.self) private var session
    @State private var isCreationShown = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height
    @State private var isListShown = false
    @State private var cardLevel = HikeCard.Level.figures
    @State private var screenHeight = 700.0

    private static let panelWidth = 340.0
    /// Laisse visible le lien « Mentions légales » de MapKit, en bas à gauche.
    private static let legalLinkHeight = 26.0
    /// iPhone en portrait : place de ce lien en bas de l'écran, à côté de la mention des cartes.
    private static let legalLinkWidth = 116.0
    @State private var creditsHeight = 14.0
    @State private var safeBottom = 0.0
    /// iPad, et iPhone en paysage : la carte garde toute la hauteur, à côté d'un panneau.
    private var isWide: Bool { width == .regular || height == .compact }
    /// Une randonnée ouverte prend la place de la liste, qui revient quand on la ferme.
    private var panelHike: SelectedHike? { isWide && model.placing == nil ? model.selection?.hike : nil }
    private var panelPlace: PlaceFocus? { isWide && model.placing == nil ? model.placeFocus : nil }
    /// Randonnée en cours d'édition : le reste de l'écran s'efface.
    private var editing: (focus: HikeFocus, editor: TrackEditor)? {
        guard let focus = model.focus, focus.isEditing, let editor = focus.editor else { return nil }
        return (focus, editor)
    }
    /// Édition d'une trace ou choix d'un endroit : seuls restent la carte et l'outil.
    private var isToolShown: Bool { editing != nil || model.placing != nil }
    private var isFollowing: Bool { model.following != nil }
    /// Barre en bas de l'écran : cachée tant qu'on ne la rappelle pas. Sur iPad, elle est en haut et ne gêne pas.
    private var isMenuHidden: Bool { (UIDevice.current.userInterfaceIdiom == .phone || width == .compact) && isCurrent && !model.isMenuShown }
    private var hasPanel: Bool { isWide && model.placing == nil && (isListShown || panelHike != nil || panelPlace != nil) }

    var body: some View {
        MapView(model: model)
            .ignoresSafeArea()
            .overlay {
                if !isAttributionAboveBar { attribution.padding(.bottom, 5).frame(maxHeight: .infinity, alignment: .bottom).ignoresSafeArea(edges: .bottom) }
            }
            // La mention occupe la bande de l'indicateur d'accueil : iOS l'efface tant que l'écran n'est pas touché.
            .persistentSystemOverlays(.hidden)
            // Tout ce qui se tape est en haut. Sans cela, l'iPad tourné pendant qu'un autre onglet est
            // affiché garde ici la place d'un clavier déjà refermé.
            .overlay {
                // Les fonds de carte sont clairs : en mode sombre, un verre sombre posé dessus serait illisible.
                controls.environment(\.colorScheme, .light).dynamicTypeSize(...DynamicTypeSize.accessibility2).ignoresSafeArea(.keyboard)
            }
            .sheet(isPresented: Binding { isListShown && !isWide } set: { if !$0 { isListShown = false } }) {
                OnMapList(model: model, isPresented: $isListShown, closesOnChoice: true)
                    .presentationDetents([.medium, .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
            .sheet(isPresented: $isCreationShown) { HelpFirst(topic: .hike) { HikeDetailsSheet(model: model) } }
            .modifier(PlaceActions(focus: model.placeFocus))
            .modifier(PlacingForms(model: model))
            .sheet(item: Bindable(model).help) { HelpSheet(topic: $0) }
            .sheet(item: Bindable(model).offlineRequest) { OfflineSheet(request: $0, library: model.offline) }
            .environment(\.isFollowing, isFollowing)
            .toolbarVisibility(isBarShown ? .automatic : .hidden, for: .tabBar)
            .background { SidebarHider(isHidden: isToolShown || isFollowing).accessibilityHidden(true) }
            .onChange(of: phase) { if phase != .active { saveNow() } }
            .onChange(of: isWide, initial: true) { model.hasLowLegalLink = !isWide }
            .onChange(of: covered, initial: true) { model.covered = covered }
            // Rotation : la randonnée ouverte ne doit pas se retrouver sous sa fiche. La carte n'a sa taille
            // définitive qu'à la fin du mouvement.
            .onChange(of: isWide) {
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    model.frameFocus()
                }
            }
            .onChange(of: model.selection?.hikeID) {
                cardLevel = .figures
                model.isMenuShown = false
            }
            .onChange(of: model.placeFocus?.place.id) { model.isMenuShown = false }
            .onChange(of: isFollowing) { isListShown = false }
    }

    /// Ce que la carte centre doit tomber dans sa partie visible.
    private var covered: EdgeInsets {
        EdgeInsets(top: isFollowing ? 84 : 60, leading: hasPanel ? Self.panelWidth + 16 : 0, bottom: 52, trailing: 0)
    }

    private var controls: some View {
        HStack(alignment: .top, spacing: 0) {
            if let hike = panelHike {
                HikeCard(hike: hike, model: model, importer: importer)
                    .frame(width: Self.panelWidth)
                    .padding([.leading, .top], 12)
                    .padding(.bottom, Self.legalLinkHeight)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            } else if let panelPlace {
                PlaceCard(focus: panelPlace, model: model)
                    .frame(width: Self.panelWidth)
                    .padding([.leading, .top], 12)
                    .padding(.bottom, Self.legalLinkHeight)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            } else if hasPanel {
                OnMapList(model: model, isPresented: $isListShown, closesOnChoice: false)
                    .frame(width: Self.panelWidth)
                    .clipShape(.rect(cornerRadius: 24))
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
                    .padding([.leading, .top], 12)
                    .padding(.bottom, Self.legalLinkHeight)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            VStack(spacing: 8) {
                if let following = model.following { FollowBar(following: following).frame(maxWidth: .infinity, alignment: .leading) }
                if !isToolShown, !isFollowing {
                    HStack(alignment: .top, spacing: 8) {
                        if !hasPanel { listButton }
                        PlaceSearch(model: model).frame(maxWidth: 420)
                        Spacer(minLength: 0)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }
                Group { messages }.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                Spacer(minLength: 0)
                mapButtons
                bottomCard
                if isAttributionAboveBar { attribution }
            }
            .padding(.bottom, bottomGap)
            .padding(.horizontal, 12)
            .padding(.top, 8)
        }
        .animation(.snappy, value: isListShown)
        .animation(.snappy, value: panelHike?.id)
        .animation(.snappy, value: panelPlace?.place.id)
        .animation(.snappy, value: isToolShown)
        .animation(.snappy, value: isMenuHidden)
        .onGeometryChange(for: Double.self) { $0.size.height } action: { screenHeight = $0 }
        .onGeometryChange(for: Double.self) { $0.safeAreaInsets.bottom } action: { safeBottom = $0 }
    }

    /// Une fiche descend jusqu'à la mention des cartes, dans la bande de l'indicateur d'accueil. Les boutons et les
    /// outils restent au-dessus : le geste d'accueil y gênerait.
    private var bottomGap: Double {
        if isWide { return Self.legalLinkHeight }
        if isBarShown { return 8 }
        let gap = creditsHeight + 10 - safeBottom
        return model.selection != nil && !isToolShown ? gap : max(8, gap)
    }

    /// Tout en bas, sous la barre d'onglets. La place y est comptée : la taille du texte ne grandit pas.
    @ViewBuilder private var attribution: some View {
        if isWide {
            // « Mentions légales » est à la même hauteur.
            credits(lines: 1).padding(.horizontal, 96)
        } else if isAttributionAboveBar {
            credits(lines: nil).padding(.horizontal, 24)
        } else {
            // Au centre s'il y a la place, sinon à droite de « Mentions légales ».
            ViewThatFits(in: .horizontal) {
                credits(lines: 1).fixedSize().padding(.horizontal, Self.legalLinkWidth - 4)
                credits(lines: isAttributionLong ? nil : 1).padding(.leading, Self.legalLinkWidth).padding(.trailing, 22)
            }
            .onGeometryChange(for: Double.self) { $0.size.height } action: { creditsHeight = $0 }
        }
    }
    private func credits(lines: Int?) -> some View {
        Text(model.background.attribution)
            .font(.caption2)
            .dynamicTypeSize(.large)
            .lineLimit(lines)
            .minimumScaleFactor(lines == nil ? 1 : 0.7)
            .multilineTextAlignment(.center)
            .foregroundStyle(.black)
            .tint(Color(uiColor: .traceoBlue))
            .padding(.horizontal, 6)
            .background(.white.opacity(0.8), in: .rect(cornerRadius: 4))
    }
    /// Plusieurs lignes sur iPhone : la place manque sous la barre d'onglets.
    private var isAttributionLong: Bool { [.topo, .satellite].contains(model.background) && !isWide }
    private var isAttributionAboveBar: Bool { isAttributionLong && isBarShown }
    private var isBarShown: Bool { !isToolShown && !isFollowing && !isMenuHidden }

    /// Randonnée ouverte (iPhone), bivouac ou POI choisi.
    private var bottomCard: some View {
        Group {
            switch model.selection {
            case _ where model.placing != nil:
                if let placing = model.placing { PlacingBar(placing: placing, model: model) }
            case .hike where editing != nil:
                if let editing { EditBar(focus: editing.focus, editor: editing.editor, model: model) }
            case .hike(let hike) where !isWide:
                HikeCard(hike: hike, model: model, importer: importer, level: $cardLevel, maxHeight: min(screenHeight * 0.62, screenHeight - 230))
            case .place where !isWide:
                if let focus = model.placeFocus { PlaceCard(focus: focus, model: model, maxHeight: min(screenHeight * 0.5, screenHeight - 230)) }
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

    /// C-15 : pas de réseau, ou Traceo ne répond pas.
    private var offlinePill: some View {
        Button(action: showSaved) {
            Label("Hors ligne", systemImage: "wifi.slash").font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!isFollowing)
        .glassEffect(.regular.interactive(!isFollowing), in: .capsule)
        .accessibilityHint(isFollowing ? "" : "Voir les randonnées enregistrées")
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var messages: some View {
        if !session.connection.isOnline { offlinePill }
        if model.isBackgroundFailing {
            Banner(text: String(localized: "Fond de carte indisponible.")) {
                Button("Réessayer") { model.reloadBackground() }.bold()
            }
        }
        if let editor = model.focus?.editor {
            if editor.canRecompute {
                Banner(text: String(localized: "Le calcul d'itinéraire ne répond pas : les segments en attente sont tracés en ligne droite.")) {
                    Button("Recalculer") { editor.recompute() }.bold()
                }
            }
            if let notice = editor.notice, notice != .routingDown {
                Banner(text: text(notice)) {
                    Button("Fermer", systemImage: "xmark") { editor.notice = nil }.labelStyle(.iconOnly)
                }
            }
        }
        if let notice = model.notice {
            Banner(text: notice) {
                Button("Fermer", systemImage: "xmark") { model.notice = nil }.labelStyle(.iconOnly)
            }
        }
    }

    private func text(_ notice: TrackEditor.Notice) -> String {
        switch notice {
        case .routeNotFound: String(localized: "Aucun chemin trouvé entre ces deux points : le segment est tracé en ligne droite (en pointillés rouges).")
        case .routingDown: ""
        case .saveFailed: String(localized: "Non enregistré : le serveur ne répond pas. Nouvel essai automatique.")
        case .publicEmpty: String(localized: "Une randonnée publique doit garder une trace : ce changement n'est pas enregistré.")
        case .tooLarge: String(localized: "Cette trace dépasse la taille maximale (500 points de passage, environ 1 000 km). Annulez ou supprimez des points.")
        case .hikeGone: String(localized: "Cette randonnée n'est plus disponible.")
        }
    }

    /// L'app passe en arrière-plan : iOS lui laisse quelques secondes pour finir d'enregistrer.
    private func saveNow() {
        let app = UIApplication.shared
        var id = UIBackgroundTaskIdentifier.invalid
        let end = { @MainActor @Sendable in
            guard id != .invalid else { return }
            app.endBackgroundTask(id)
            id = .invalid
        }
        id = app.beginBackgroundTask(expirationHandler: end)
        Task {
            await model.saveNow()
            end()
        }
    }

    private var mapButtons: some View {
        HStack(alignment: .bottom) {
            layerButtons
            Spacer()
            if isMenuHidden, !isToolShown, !isFollowing {
                menuButton
                Spacer()
            }
            if !isToolShown { createButton }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// Rappelle la barre d'onglets.
    private var menuButton: some View {
        Button { model.isMenuShown = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "map.fill").font(.title3)
                Image(systemName: "chevron.up").font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 18)
            .frame(height: 48)
            .contentShape(.capsule)
        }
        .glassEffect(.regular.interactive(), in: .capsule)
        .overlay(alignment: .topTrailing) {
            if let badge {
                badge.font(.caption.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20).background(.red, in: .capsule).offset(x: 2, y: -6).allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Afficher le menu")
        .accessibilityValue(badge ?? Text(verbatim: ""))
        .accessibilityAction { model.isMenuShown = true }
    }

    private var createButton: some View {
        Menu {
            if !isFollowing {
                Button("Nouvelle randonnée", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { isCreationShown = true }
                Button("Importer un GPX", systemImage: "square.and.arrow.down") { importer.pick() }
                Divider()
            }
            PlaceCreationButtons(model: model)
        } label: {
            Image(systemName: "plus").font(.title2.weight(.semibold)).foregroundStyle(.white).frame(width: 48, height: 48).contentShape(.circle)
        }
        .glassEffect(.regular.tint(Color(uiColor: .traceoBlue)).interactive(), in: .circle)
        .accessibilityLabel(isFollowing ? "Ajouter un bivouac ou un POI" : "Créer")
    }

    private var layerButtons: some View {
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

/// « Créer » : l'endroit se choisit ensuite sur la carte.
struct PlaceCreationButtons: View {
    let model: MapModel
    var onStart: () -> Void = {}

    var body: some View {
        ForEach(Place.Kind.allCases, id: \.self) { kind in
            Button(kind.label, systemImage: kind.symbol) {
                model.startCreating(kind)
                onStart()
            }
        }
    }
}

/// Une fois l'endroit confirmé : la fiche du nouveau point, ou la demande de déplacement. Fermer sans
/// enregistrer revient à la croix, sans perdre la saisie.
private struct PlacingForms: ViewModifier {
    let model: MapModel

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding { model.placing?.draft } set: { model.placing?.draft = $0 }) { draft in
                PlaceForm(draft: draft, purpose: .creation) { _ in try await model.create(draft) }
            }
            .sheet(item: Binding { model.placing?.proposal } set: { model.placing?.proposal = $0 }) { proposal in
                if let focus = model.placeFocus { ProposalForm(proposal: proposal.content, focus: focus) { model.stopPlacing() } }
            }
    }
}

/// Sur iPad, `toolbarVisibility` masque la barre d'onglets mais pas la barre latérale.
private struct SidebarHider: UIViewControllerRepresentable {
    let isHidden: Bool

    final class Coordinator { var hidByUs = false }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let isHidden = isHidden, state = context.coordinator
        // Au premier affichage, la vue n'est pas encore dans les onglets.
        Task { @MainActor in
            guard let sidebar = controller.tabBarController?.sidebar else { return }
            if isHidden, !sidebar.isHidden {
                sidebar.isHidden = true
                state.hidByUs = true
            } else if !isHidden, state.hidByUs {
                sidebar.isHidden = false
                state.hidByUs = false
            }
        }
    }
}
