import SwiftUI
import TraceoKit

struct RootView: View {
    @State private var session = Session()

    var body: some View {
        Group {
            switch session.state {
            case .starting: ProgressView().controlSize(.large)
            case .signedOut: AuthScreen()
            case .unreachable: UnreachableScreen()
            // Un autre compte repart d'écrans neufs.
            case .signedIn(let user): MainTabs(user: user, session: session).id(user.id)
            }
        }
        .environment(session)
        // « Ouvrir avec Traceo » : le fichier attend la connexion s'il le faut.
        .onOpenURL { url in if url.isFileURL { session.receivedFile = GPXImporter.read(url) } }
        .task { if session.state == .starting { await session.resume() } }
    }
}

private struct UnreachableScreen: View {
    @Environment(Session.self) private var session

    var body: some View {
        ContentUnavailableView {
            Label("Le serveur ne répond pas", systemImage: "wifi.slash")
        } description: {
            Text("Vous restez connecté à \(session.server.display). Vérifiez votre réseau, puis réessayez.")
        } actions: {
            Button("Réessayer") { Task { await session.resume() } }.buttonStyle(.borderedProminent).tint(Color(uiColor: .traceoBlue))
            Button("Se déconnecter", role: .destructive) { Task { await session.logOut() } }
        }
    }
}

struct MainTabs: View {
    enum Section: Hashable { case map, records, account, search }

    let user: User
    @Environment(Session.self) private var session
    @State private var section = Section.map
    @State private var map: MapModel
    @State private var importer: GPXImporter
    @State private var records: RecordsModel
    /// Pour le seul administrateur.
    @State private var admin: AdminModel?
    @Environment(\.scenePhase) private var phase
    @State private var profiles = ProfileNavigator()
    @State private var isCreationShown = false
    /// À montrer à l'arrivée, l'un après l'autre.
    @State private var greeting: Greeting?

    private enum Greeting: Identifiable { case legal, help; var id: Self { self } }

    init(user: User, session: Session) {
        self.user = user
        let map = MapModel(session: session, userID: user.id)
        _map = State(initialValue: map)
        _importer = State(initialValue: GPXImporter(session: session, map: map))
        _admin = State(initialValue: user.isAdmin ? AdminModel(session: session, map: map) : nil)
        let records = RecordsModel(session: session)
        _records = State(initialValue: records)
        // C-21 : sans réseau, l'app s'ouvre sur les randonnées enregistrées.
        if !session.connection.isOnline {
            records.section = .offline
            _section = State(initialValue: .records)
        }
    }

    var body: some View {
        @Bindable var session = session
        TabView(selection: Binding { section } set: {
            // « Carte » touché depuis la carte : la barre a fini de servir.
            if $0 == section { map.isMenuShown = false }
            section = $0
        }) {
            Tab("Carte", systemImage: "map", value: .map) { MapScreen(model: map, importer: importer, isCurrent: section == .map, badge: badge, showSaved: showSaved) }
            Tab("Enregistrements", systemImage: "bookmark", value: .records) {
                RecordsScreen(model: records, map: map, importer: importer) { section = .map }
            }
            Tab("Compte", systemImage: "person.crop.circle", value: .account) { AccountScreen(user: user, admin: admin) }
                .badge(badge)
            // Sur iPhone, iOS laisserait la loupe à part, à droite, même quand la barre est réduite.
            Tab("Rechercher", systemImage: "magnifyingglass", value: .search, role: UIDevice.current.userInterfaceIdiom == .phone ? nil : .search) {
                SearchScreen(map: map) { section = .map }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // iOS ne sait réduire la barre que pendant un défilement ; sur la carte de l'iPhone, MapScreen la cache.
        .tabBarMinimizeBehavior(.onScrollDown)
        .environment(profiles)
        .environment(map.offline)
        .sheet(item: Bindable(profiles).shown) { profile in
            ProfileSheet(login: profile.id) { item in
                map.open(item)
                section = .map
            }
        }
        .modifier(GPXImportPresenter(importer: importer) { section = .map })
        .task {
            admin?.showMap = { section = .map }
            await admin?.loadRequests()
        }
        .task {
            await map.start()
            if await session.legalTextsChanged() { greeting = .legal } else { offerHelp() }
        }
        .sheet(item: $greeting, onDismiss: offerHelp) { greeting in
            switch greeting {
            case .legal: LegalChangeSheet()
            case .help: HelpSheet(topic: .map)
            }
        }
        .sheet(isPresented: $isCreationShown) { HelpFirst(topic: .hike) { HikeDetailsSheet(model: map) { section = .map } } }
        .focusedSceneValue(\.mainActions, MainActions(show: { if !isBusy { section = $0 } }, createHike: isBusy ? nil : { isCreationShown = true }) {
            section = .map
            map.locate()
        })
        // Seulement à l'arrivée sur la carte : cachée en la quittant, la barre manquerait aussi à l'onglet suivant.
        .onChange(of: section) { if section == .map { map.isMenuShown = false } }
        .onChange(of: session.connection.isOnline) { if session.connection.isOnline { Task { await map.connected() } } }
        .onChange(of: phase) { if phase == .active, !session.connection.isOnline { session.connection.check() } }
        // Un fichier reçu pendant un suivi attend sa fin.
        .onChange(of: map.following == nil ? session.receivedFile?.name : nil, initial: true) {
            guard map.following == nil, let file = session.receivedFile else { return }
            session.receivedFile = nil
            Task { if await importer.send(file) { section = .map } }
        }
        .alert("Bienvenue sur Traceo", isPresented: Binding { session.welcome != nil } set: { if !$0 { session.welcome = nil } }) {
            Button("OK") { session.welcome = nil; offerHelp() }
        } message: {
            Text(session.welcome ?? "")
        }
    }

    /// Demandes en attente de l'administrateur, ou adresse à vérifier.
    private var badge: Text? {
        if let count = admin?.requests?.count, count > 0 { return Text(count.formatted()) }
        return user.needsEmailVerification ? Text(verbatim: "!") : nil
    }

    /// Édition, choix d'un endroit ou suivi : la carte garde l'écran.
    private var isBusy: Bool { map.following != nil || map.placing != nil || map.focus?.isEditing == true }

    /// L'aide de la carte, une fois par compte, quand rien d'autre n'est ouvert.
    private func offerHelp() {
        guard greeting == nil, session.welcome == nil, section == .map, map.selection == nil, !isBusy, session.needsHelp(.map) else { return }
        greeting = .help
    }

    private func showSaved() {
        records.section = .offline
        section = .records
    }
}
