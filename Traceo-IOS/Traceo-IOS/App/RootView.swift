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

    init(user: User, session: Session) {
        self.user = user
        _map = State(initialValue: MapModel(session: session, userID: user.id))
    }

    var body: some View {
        @Bindable var session = session
        TabView(selection: $section) {
            Tab("Carte", systemImage: "map", value: .map) { MapScreen(model: map) }
            Tab("Enregistrements", systemImage: "bookmark", value: .records) {
                ComingSoon(title: "Mes enregistrements", systemImage: "bookmark")
            }
            Tab("Compte", systemImage: "person.crop.circle", value: .account) { AccountScreen(user: user) }
                .badge(user.needsEmailVerification ? Text(verbatim: "!") : nil)
            Tab("Rechercher", systemImage: "magnifyingglass", value: .search, role: .search) {
                ComingSoon(title: "Rechercher", systemImage: "magnifyingglass")
            }
        }
        .tabViewStyle(.sidebarAdaptable)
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
