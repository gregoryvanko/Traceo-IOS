import Observation
import SwiftUI
import TraceoKit

/// Administration, pour le seul administrateur ; le serveur contrôle chaque appel.
@Observable final class AdminModel {
    /// Demandes en attente, les plus anciennes d'abord ; `nil` : pas encore lues.
    private(set) var requests: [AdminRequest]?
    private(set) var problem: String?
    @ObservationIgnored let map: MapModel
    @ObservationIgnored var showMap: () -> Void = {}
    @ObservationIgnored private let session: Session

    init(session: Session, map: MapModel) { (self.session, self.map) = (session, map) }

    func loadRequests() async {
        do {
            requests = try await session.guarded { try await $0.adminRequests() }
            problem = nil
        } catch {
            if !Task.isCancelled { problem = message(for: error) }
        }
    }

    /// Accepter fait le changement aussitôt.
    func answer(_ request: AdminRequest, accept: Bool) async throws {
        do {
            try await session.guarded { try await $0.answerRequest(request.id, accept: accept) }
        } catch let error as APIError where error.code == "REQUEST_NOT_FOUND" {
            await loadRequests()
            throw error
        }
        requests?.removeAll { $0.id == request.id }
        map.administered(placeID: request.place.id)
        // Un point supprimé emporte ses autres demandes.
        await loadRequests()
    }

    func open(_ item: RecordItem) {
        map.open(item)
        showMap()
    }
}

struct AdminScreen: View {
    let model: AdminModel

    var body: some View {
        List {
            NavigationLink { AdminRequests(model: model) } label: { Label("Demandes", systemImage: "tray") }.badge(model.requests?.count ?? 0)
            NavigationLink { AdminReviews(model: model) } label: { Label("Avis", systemImage: "star") }
            NavigationLink { AdminUsers(model: model) } label: { Label("Utilisateurs", systemImage: "person.2") }
            NavigationLink { AdminHikes(model: model) } label: { Label("Randonnées", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
            NavigationLink { AdminPlaces(model: model) } label: { Label("Bivouacs et POI", systemImage: "tent") }
            NavigationLink { AdminLogs() } label: { Label("Logs", systemImage: "list.bullet.rectangle") }
            NavigationLink { AdminSettings() } label: { Label("Paramètres", systemImage: "gearshape") }
        }
        .navigationTitle("Administration")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.loadRequests() }
        .refreshable { await model.loadRequests() }
    }
}

/// Liste globale : recherche sans accents ni majuscules, nombre d'éléments, panne.
struct AdminList<Item: Identifiable & Sendable, Row: View>: View {
    let title: LocalizedStringKey
    let prompt: LocalizedStringKey
    /// Change après une action : la liste est relue.
    var version = 0
    let load: (APIClient) async throws -> AreaContent<Item>
    let texts: (Item) -> [String?]
    @ViewBuilder let row: (Item) -> Row
    @Environment(Session.self) private var session
    @State private var content: AreaContent<Item>?
    @State private var problem: String?
    @State private var search = ""

    private var shown: [Item] {
        let text = search.trimmed
        let items = content?.items ?? []
        return text.isEmpty ? items : items.filter { texts($0).contains { $0?.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil } }
    }

    var body: some View {
        List {
            if let problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle")
                    Button("Réessayer") { Task { await read() } }
                }
            }
            if let content {
                let shown = shown
                Section {
                    ForEach(shown) { row($0) }
                } header: {
                    Text("\(shown.count) sur \(content.items.count)")
                } footer: {
                    if content.isTruncated { Text("Liste trop longue : seuls les 2 000 plus récents sont affichés.") }
                }
            }
        }
        .overlay {
            if content == nil { if problem == nil { ProgressView() } }
            else if shown.isEmpty { ContentUnavailableView("Rien à afficher.", systemImage: "magnifyingglass") }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(prompt))
        .autocorrectionDisabled()
        .task(id: version) { await read() }
        .refreshable { await read() }
    }

    private func read() async {
        do {
            let load = load
            content = try await session.guarded { try await load($0) }
            problem = nil
        } catch {
            if !Task.isCancelled { problem = message(for: error) }
        }
    }
}

/// Ligne qui ouvre son contenu, avec son auteur.
private struct AdminRow<Content: View>: View {
    let open: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) { content }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func failure(_ problem: Binding<String?>) -> some View {
        alert("Changement impossible", isPresented: Binding { problem.wrappedValue != nil } set: { if !$0 { problem.wrappedValue = nil } }) {
            Button("OK") {}
        } message: {
            Text(problem.wrappedValue ?? "")
        }
    }
}

private extension Binding where Value == Bool {
    init<Item>(_ item: Binding<Item?>) { self.init { item.wrappedValue != nil } set: { if !$0 { item.wrappedValue = nil } } }
}

// MARK: Randonnées

private struct AdminHikes: View {
    let model: AdminModel
    @Environment(Session.self) private var session
    @State private var version = 0
    @State private var renamed: AdminHike?
    @State private var exported: AdminHike?
    @State private var deleted: AdminHike?
    @State private var published: Publishing?
    @State private var unpublished: Publishing?
    @State private var problem: String?

    var body: some View {
        AdminList(title: "Randonnées", prompt: "Chercher un titre ou un auteur", version: version) { try await $0.adminHikes() } texts: { [$0.hike.title, $0.owner.login] } row: { item in
            let hike = item.hike
            AdminRow { model.open(.hike(hike, isMine: isMine(item))) } content: {
                Text(hike.title).font(.headline)
                Text(Figures.line(distance: hike.distance, ascent: hike.ascent, stageCount: hike.stageCount)).font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text(details(item))
                    RatingBadge(summary: hike.reviews)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .contextMenu { actions(item) }
            .swipeActions {
                Button("Supprimer", systemImage: "trash") { deleted = item }.tint(.red)
                Button("Renommer", systemImage: "pencil") { renamed = item }.tint(.accentColor)
            }
        }
        .sheet(item: $renamed) { item in
            RenameSheet(title: item.hike.title) { title in
                try await model.map.rename(item.id, to: title)
                version += 1
            }
        }
        .sheet(item: $exported) { GPXExportSheet(id: $0.id, title: $0.hike.title, stages: []) }
        .modifier(PublishingActions(published: $published, unpublished: $unpublished, model: model.map) { version += 1 })
        .confirmationDialog("Supprimer la randonnée « \(deleted?.hike.title ?? "") » ?", isPresented: Binding($deleted), titleVisibility: .visible, presenting: deleted) { item in
            Button("Supprimer définitivement", role: .destructive) {
                Task {
                    do { try await model.map.delete(item.id) } catch { problem = message(for: error) }
                    version += 1
                }
            }
        } message: { item in
            Text(isMine(item) ? "Ses bivouacs sont conservés." : "Elle appartient à \(item.owner.login ?? String(localized: "Utilisateur supprimé")). Ses bivouacs sont conservés.")
        }
        .failure($problem)
    }

    private func isMine(_ item: AdminHike) -> Bool { item.owner.id == session.user?.id }

    private func details(_ item: AdminHike) -> String {
        [String(localized: item.hike.isPublic ? "publique" : "privée"), Figures.byline(isMine: isMine(item), item.owner.login),
         item.hike.updatedAt.map { String(localized: "modifiée le \(Figures.date($0))") }].compactMap(\.self).joined(separator: " · ")
    }

    @ViewBuilder private func actions(_ item: AdminHike) -> some View {
        let publishing = Publishing(id: item.id, title: item.hike.title, description: nil, isMine: isMine(item))
        Button("Renommer", systemImage: "pencil") { renamed = item }
        if item.hike.stageCount > 0 { Button("Exporter en GPX", systemImage: "arrow.down.document") { exported = item } }
        if item.hike.isPublic { Button("Rendre privée", systemImage: "lock") { unpublished = publishing } }
        else if publishing.isMine { Button("Publier", systemImage: "globe") { published = publishing } }
        Button("Supprimer", systemImage: "trash", role: .destructive) { deleted = item }
    }
}

private struct RenameSheet: View {
    @State var title: String
    let submit: (String) async throws -> Void

    var body: some View {
        FormSheet(title: "Renommer", confirm: "Enregistrer", isValid: !title.isBlank) { try await submit(title.trimmed) } fields: {
            TextField("Titre", text: $title)
        }
    }
}

// MARK: Bivouacs et POI

private struct AdminPlaces: View {
    let model: AdminModel
    @Environment(Session.self) private var session
    @State private var version = 0
    @State private var deleted: AdminPlace?
    @State private var problem: String?

    var body: some View {
        AdminList(title: "Bivouacs et POI", prompt: "Chercher un nom ou un auteur", version: version) { try await $0.adminPlaces() } texts: { [$0.place.name, $0.place.creator] } row: { item in
            let place = item.place
            Button { model.open(.place(place, isMine: isMine(place), hikeCount: nil)) } label: {
                HStack(spacing: 12) {
                    Image(uiImage: MarkerArt.image(for: [.place(place)])).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.displayName).font(.headline)
                        HStack(spacing: 6) {
                            Text(details(item))
                            RatingBadge(summary: place.reviews)
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .contextMenu { Button("Supprimer", systemImage: "trash", role: .destructive) { deleted = item } }
            .swipeActions { Button("Supprimer", systemImage: "trash") { deleted = item }.tint(.red) }
        }
        .confirmationDialog("Supprimer « \(deleted?.place.displayName ?? "") » ?", isPresented: Binding($deleted), titleVisibility: .visible, presenting: deleted) { item in
            Button("Supprimer définitivement", role: .destructive) { Task { await delete(item.place) } }
        } message: { item in
            Text(consequences(item))
        }
        .failure($problem)
    }

    private func isMine(_ place: Place) -> Bool { place.creatorID == session.user?.id }

    private func details(_ item: AdminPlace) -> String {
        var parts = [item.place.kind.label, Figures.byline(isMine: isMine(item.place), item.place.creator)]
        if item.place.isPending { parts.append(String(localized: "Pas encore public")) }
        if let count = item.hikeCount, count > 0 { parts.append(String(localized: "randonnées : \(count)")) }
        if let date = item.updatedAt { parts.append(String(localized: "modifié le \(Figures.date(date))")) }
        return parts.joined(separator: " · ")
    }

    private func consequences(_ item: AdminPlace) -> String {
        var parts = [String(localized: "Il disparaît pour tout le monde, avec ses photos, ses avis et les favoris. Son créateur n'est pas prévenu. C'est définitif.")]
        if let count = item.hikeCount, count > 0 { parts.append(String(localized: "Randonnées qui l'utilisent, où son point deviendra une fin d'étape sans bivouac : \(count).")) }
        let requests = model.requests?.count { $0.place.id == item.id } ?? 0
        if requests > 0 { parts.append(String(localized: "Demandes en attente à son sujet, qui seront effacées : \(requests).")) }
        return parts.joined(separator: " ")
    }

    private func delete(_ place: Place) async {
        do {
            try await session.guarded { try await $0.deletePlace(place) }
        } catch {
            problem = message(for: error)
        }
        model.map.administered(placeID: place.id)
        version += 1
        await model.loadRequests()
    }
}

// MARK: Avis

private struct AdminReviews: View {
    let model: AdminModel
    @Environment(Session.self) private var session
    @State private var version = 0
    @State private var deleted: AdminReview?
    @State private var problem: String?

    var body: some View {
        AdminList(title: "Avis", prompt: "Chercher un texte, un titre ou un auteur", version: version) { try await $0.adminReviews() } texts: { [$0.review.comment, $0.title, $0.review.author] } row: { item in
            AdminRow { Task { await open(item) } } content: {
                HStack(spacing: 8) {
                    Stars(rating: item.review.rating)
                    Text(item.title).font(.headline)
                }
                Text(item.review.comment).font(.subheadline).lineLimit(6)
                Text(details(item)).font(.footnote).foregroundStyle(.secondary)
            }
            .contextMenu { Button("Supprimer l'avis", systemImage: "trash", role: .destructive) { deleted = item } }
            .swipeActions { Button("Supprimer", systemImage: "trash") { deleted = item }.tint(.red) }
        }
        .confirmationDialog("Supprimer l'avis de « \(name(deleted)) » ?", isPresented: Binding($deleted), titleVisibility: .visible, presenting: deleted) { item in
            Button("Supprimer définitivement", role: .destructive) { Task { await delete(item) } }
        } message: { item in
            Text("Sur « \(item.title) ». La note moyenne est recalculée ; son auteur n'est pas prévenu. C'est définitif.")
        }
        .failure($problem)
    }

    private func name(_ item: AdminReview?) -> String { item?.review.author ?? String(localized: "Utilisateur supprimé") }

    private func details(_ item: AdminReview) -> String {
        [name(item), item.review.updatedAt.map(Figures.date), item.isHidden ? String(localized: "caché (randonnée privée)") : nil].compactMap(\.self).joined(separator: " · ")
    }

    private func open(_ item: AdminReview) async {
        do {
            switch item.target {
            case .hike(let id):
                model.map.openHike(id, title: item.title)
                model.showMap()
            case .bivouac(let id):
                model.open(.place(try await session.guarded { try await $0.openPlace(.bivouac, id) }.place, isMine: false, hikeCount: nil))
            }
        } catch {
            problem = message(for: error)
        }
    }

    private func delete(_ item: AdminReview) async {
        do {
            try await session.guarded { try await $0.deleteReview(item.id, on: item.target) }
        } catch let error as APIError where error.code == "REVIEW_NOT_FOUND" {
            // Déjà supprimé ailleurs.
        } catch {
            problem = message(for: error)
        }
        version += 1
    }
}

// MARK: Utilisateurs

private struct AdminUsers: View {
    let model: AdminModel

    var body: some View {
        AdminList(title: "Utilisateurs", prompt: "Chercher un pseudo") { try await $0.adminUsers() } texts: { [$0.login] } row: { user in
            NavigationLink { AdminUserPage(user: user, model: model) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(user.login).font(.headline)
                        if user.isAdmin { Text("Administrateur").font(.footnote.weight(.semibold)).foregroundStyle(Color.accentColor) }
                    }
                    Text("Randonnées : \(user.hikes) · Bivouacs : \(user.bivouacs) · POI : \(user.pois)").font(.subheadline).foregroundStyle(.secondary)
                    Text("Inscrit le \(user.createdAt.map(Figures.date) ?? "–") · dernière visite : \(user.lastSeenAt.map(Figures.date) ?? String(localized: "jamais"))").font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Ses chiffres, comme dans son « Mon compte », sans son adresse e-mail.
private struct AdminUserPage: View {
    let user: AdminUser
    let model: AdminModel
    @Environment(Session.self) private var session
    @Environment(ProfileNavigator.self) private var profiles
    @Environment(\.dismiss) private var dismiss
    @State private var summary: AccountSummary?
    @State private var problem: String?
    @State private var isDeletionShown = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Pseudo", value: user.login)
                if user.isAdmin { LabeledContent("Rôle", value: String(localized: "Administrateur")) }
                if let date = user.createdAt.map(Figures.date) { LabeledContent("Inscription", value: date) }
                LabeledContent("Dernière visite", value: user.lastSeenAt.map { $0.formatted(date: .numeric, time: .shortened) } ?? String(localized: "jamais"))
                Button("Voir son profil public") { profiles.open(user.login) }
                NavigationLink("Voir ses logs") { AdminLogs(filter: LogFilter(author: .login(user.login))) }
            }
            if let summary { AccountFigures(summary: summary, isMine: false) } else if let problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle")
                    Button("Réessayer") { Task { await load() } }
                }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
            if !user.isAdmin { Section { Button("Supprimer cet utilisateur", role: .destructive) { isDeletionShown = true } } }
        }
        .navigationTitle(user.login)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(isPresented: $isDeletionShown) {
            AdminUserDeletion(user: user) {
                model.map.reload()
                Task { await model.loadRequests() }
                dismiss()
            }
        }
    }

    private func load() async {
        problem = nil
        do { summary = try await session.guarded { try await $0.adminSummary(of: user.id) } } catch { if !Task.isCancelled { problem = message(for: error) } }
    }
}

/// ADM-04 : ce qui part, ce qui reste, puis la confirmation.
private struct AdminUserDeletion: View {
    let user: AdminUser
    let onDone: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var footprint: AccountFootprint?
    @State private var isWorking = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
                Section {
                    if let footprint { FootprintRows(footprint: footprint) } else if problem == nil { ProgressView().frame(maxWidth: .infinity) }
                } header: {
                    Text("Supprimer le compte de « \(user.login) » ?")
                } footer: {
                    Text("Ses logs et ses favoris sont supprimés aussi. C'est définitif.")
                }
                Section {
                    Button(role: .destructive) { delete() } label: {
                        HStack {
                            Label { Text("Supprimer définitivement") } icon: { Image(systemName: "trash").foregroundStyle(.red) }
                            if isWorking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isWorking || footprint == nil)
                }
            }
            .navigationTitle("Supprimer cet utilisateur")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer", systemImage: "xmark") { dismiss() } } }
            .task {
                do { footprint = try await session.guarded { try await $0.adminFootprint(of: user.id) } } catch { if !Task.isCancelled { problem = message(for: error) } }
            }
        }
        .interactiveDismissDisabled(isWorking)
    }

    private func delete() {
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do {
                try await session.guarded { try await $0.adminDelete(user: user.id) }
                dismiss()
                onDone()
            } catch {
                problem = message(for: error)
            }
        }
    }
}
