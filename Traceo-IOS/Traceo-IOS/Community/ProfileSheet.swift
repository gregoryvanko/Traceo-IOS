import Observation
import SwiftUI
import TraceoKit

/// Profil public ouvert par-dessus l'application, d'où que vienne le pseudo touché.
@Observable final class ProfileNavigator {
    struct Shown: Identifiable { let id: String }
    var shown: Shown?
    func open(_ login: String) { shown = Shown(id: login) }
}

/// Phrase dont le pseudo, souligné, ouvre le profil (B-40).
struct LoginLine: View {
    let text: String
    /// `nil` : utilisateur supprimé, sans profil.
    let login: String?
    @Environment(ProfileNavigator.self) private var profiles
    @Environment(\.isFollowing) private var isFollowing

    var body: some View {
        if let login, !isFollowing {
            Button { profiles.open(login) } label: { Text(underlined(login)).multilineTextAlignment(.leading).contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityHint("Voir le profil de \(login)")
        } else {
            Text(text)
        }
    }

    private func underlined(_ login: String) -> AttributedString {
        var result = AttributedString(text)
        // Depuis la fin : « par » peut aussi être un pseudo.
        if let range = result.range(of: login, options: .backwards) {
            result[range].underlineStyle = .single
            result[range].foregroundColor = .primary
        }
        return result
    }
}

/// Profil public : initiale, pseudo, mois d'inscription, ce que la personne partage.
struct ProfileSheet: View {
    let login: String
    let open: (RecordItem) -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var profile: UserProfile?
    @State private var problem: String?
    @State private var kind = PublicKind.hikes
    @State private var pager = PublicPager()

    var body: some View {
        NavigationStack {
            List {
                Section { header.listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)) }
                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                        Button("Réessayer") { Task { await load() } }
                    }
                } else if let profile {
                    Section {
                        Picker("Afficher", selection: $kind) {
                            Text("Randonnées (\(profile.hikes))").tag(PublicKind.hikes)
                            Text("Bivouacs et POI (\(profile.places))").tag(PublicKind.places)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                    PublicRows(pager: pager, style: .profile, empty: kind == .hikes ? "Aucune randonnée publique." : "Aucun bivouac ni POI partagé avec la communauté.") { item in
                        dismiss()
                        open(item)
                    }
                    .task(id: kind) { await loadContent() }
                } else {
                    Section { ProgressView().frame(maxWidth: .infinity) }
                }
            }
            .listSectionSpacing(.compact)
            .navigationTitle("Profil public")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer", systemImage: "xmark") { dismiss() } } }
            .task { await load() }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text(login.prefix(1).uppercased())
                .font(.title.bold())
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(Color(uiColor: .traceoBlue), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(profile?.login ?? login).font(.title2.bold())
                if let month = profile.flatMap({ Figures.month($0.since) }) {
                    Text("Membre depuis \(month)").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        problem = nil
        do {
            profile = try await session.guarded { try await $0.profile(of: login) }
        } catch {
            if !Task.isCancelled { problem = message(for: error) }
        }
    }

    private func loadContent() async {
        let (session, login, kind) = (session, login, kind)
        await pager.load(kind) { page in try await session.guarded { try await $0.publicContent(of: login, kind, page: page) } }
    }
}
