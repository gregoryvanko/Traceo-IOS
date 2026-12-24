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

    init(user: User, session: Session) {
        self.user = user
        let map = MapModel(session: session, userID: user.id)
        _map = State(initialValue: map)
        _importer = State(initialValue: GPXImporter(session: session, map: map))
    }

    var body: some View {
        @Bindable var session = session
        TabView(selection: $section) {
            Tab("Carte", systemImage: "map", value: .map) { MapScreen(model: map, importer: importer) }
            Tab("Enregistrements", systemImage: "bookmark", value: .records) {
                RecordsScreen(session: session, map: map, importer: importer) { section = .map }
            }
            Tab("Compte", systemImage: "person.crop.circle", value: .account) { AccountScreen(user: user) }
                .badge(user.needsEmailVerification ? Text(verbatim: "!") : nil)
            Tab("Rechercher", systemImage: "magnifyingglass", value: .search, role: .search) {
                ComingSoon(title: "Rechercher", systemImage: "magnifyingglass")
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .modifier(GPXImportPresenter(importer: importer) { section = .map })
        .onChange(of: session.receivedFile?.name, initial: true) {
            guard let file = session.receivedFile else { return }
            session.receivedFile = nil
            Task { if await importer.send(file) { section = .map } }
        }
        .alert("Bienvenue sur Traceo", isPresented: Binding { session.welcome != nil } set: { if !$0 { session.welcome = nil } }) {
            Button("OK") {}
        } message: {
            Text(session.welcome ?? "")
        }
    }
}

/// Onglets construits dans les lots suivants.
private struct ComingSoon: View {
    let title: LocalizedStringKey
    let systemImage: String

    var body: some View {
        NavigationStack {
            ContentUnavailableView("Bientôt disponible", systemImage: systemImage, description: Text("Cette partie de Traceo arrive dans une prochaine version de l'application."))
                .navigationTitle(title)
        }
    }
}
