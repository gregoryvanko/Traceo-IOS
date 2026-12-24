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
            Button("Réessayer") { Task { await session.resume() } }.buttonStyle(.borderedProminent)
            Button("Se déconnecter", role: .destructive) { Task { await session.logOut() } }
        }
    }
}

struct MainTabs: View {
    private enum Section: Hashable { case map, records, account, search }

    let user: User
    @Environment(Session.self) private var session
    @State private var section = Section.map
    @State private var map: MapModel
    @State private var importer: GPXImporter
    @State private var records: RecordsModel
    @Environment(\.scenePhase) private var phase
    @State private var profiles = ProfileNavigator()

    init(user: User, session: Session) {
        self.user = user
        let map = MapModel(session: session, userID: user.id)
        _map = State(initialValue: map)
        _importer = State(initialValue: GPXImporter(session: session, map: map))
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
        TabView(selection: $section) {
            Tab("Carte", systemImage: "map", value: .map) { MapScreen(model: map, importer: importer, showSaved: showSaved) }
            Tab("Enregistrements", systemImage: "bookmark", value: .records) {
                RecordsScreen(model: records, map: map, importer: importer) { section = .map }
            }
            Tab("Compte", systemImage: "person.crop.circle", value: .account) { AccountScreen(user: user) }
                .badge(user.needsEmailVerification ? Text(verbatim: "!") : nil)
            Tab("Rechercher", systemImage: "magnifyingglass", value: .search, role: .search) {
                SearchScreen(map: map) { section = .map }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .environment(profiles)
        .environment(map.offline)
        .sheet(item: Bindable(profiles).shown) { profile in
            ProfileSheet(login: profile.id) { item in
                map.open(item)
                section = .map
            }
        }
        .modifier(GPXImportPresenter(importer: importer) { section = .map })
        .task { await map.start() }
        .onChange(of: session.connection.isOnline) { if session.connection.isOnline { Task { await map.connected() } } }
        .onChange(of: phase) { if phase == .active, !session.connection.isOnline { session.connection.check() } }
        // Un fichier reçu pendant un suivi attend sa fin.
        .onChange(of: map.following == nil ? session.receivedFile?.name : nil, initial: true) {
            guard map.following == nil, let file = session.receivedFile else { return }
            session.receivedFile = nil
            Task { if await importer.send(file) { section = .map } }
        }
        .alert("Bienvenue sur Traceo", isPresented: Binding { session.welcome != nil } set: { if !$0 { session.welcome = nil } }) {
            Button("OK") {}
        } message: {
            Text(session.welcome ?? "")
        }
    }

    private func showSaved() {
        records.section = .offline
        section = .records
    }
}
