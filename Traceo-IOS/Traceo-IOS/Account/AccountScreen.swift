import SwiftUI
import TraceoKit

struct AccountScreen: View {
    let user: User
    /// `nil` : pas administrateur.
    let admin: AdminModel?
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @Environment(ProfileNavigator.self) private var profiles
    @State private var summary: AccountSummary?
    @State private var problem: String?
    @State private var verificationMessage: String?
    @State private var isConfirmingLogOut = false
    @State private var isSending = false
    @State private var unsaved = 0
    @Environment(OfflineLibrary.self) private var offline

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Pseudo", value: user.login)
                    if user.isAdmin {
                        LabeledContent("Rôle", value: String(localized: "Administrateur"))
                    } else if let email = user.email {
                        LabeledContent("Adresse e-mail", value: email)
                    }
                    if let month = summary.flatMap({ Figures.month($0.since) }) { LabeledContent("Inscription", value: month) }
                    Button("Voir mon profil public") { profiles.open(user.login) }
                }
                if let admin {
                    Section { NavigationLink { AdminScreen(model: admin) } label: { Label("Administration", systemImage: "wrench.and.screwdriver") }.badge(admin.requests?.count ?? 0) }
                }
                if user.needsEmailVerification { verification }
                if let summary { AccountFigures(summary: summary, isMine: true) } else if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                        Button("Réessayer") { Task { await load() } }
                    }
                } else {
                    Section { ProgressView().frame(maxWidth: .infinity) }
                }
                Section("Application") {
                    LabeledContent("Serveur", value: session.server.display)
                    Button("Langue") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                    LegalLinks(server: session.server)
                }
                Section { NavigationLink { HelpList() } label: { Label("Aide", systemImage: "questionmark.circle") } }
                AccountDataSection(user: user)
                Section {
                    Button("Se déconnecter", role: .destructive) {
                        // Les points en attente partent d'abord, s'ils le peuvent (C-24).
                        isSending = true
                        Task {
                            await offline.sync()
                            unsaved = await offline.drafts.all().count
                            isSending = false
                            isConfirmingLogOut = true
                        }
                    }
                        .disabled(isSending)
                        .confirmationDialog("Se déconnecter ?", isPresented: $isConfirmingLogOut, titleVisibility: .visible) {
                            Button(losses.isEmpty ? "Se déconnecter" : "Se déconnecter et effacer", role: .destructive) {
                                Task {
                                    await offline.clear()
                                    await session.logOut()
                                }
                            }
                        } message: {
                            if !losses.isEmpty { Text(losses) }
                        }
                } footer: {
                    Text("Pour changer de serveur, déconnectez-vous d'abord.")
                }
            }
            .navigationTitle("Mon compte")
            .refreshable { await load() }
            .task { await load() }
        }
    }

    /// Ce que la déconnexion efface de l'appareil (C-05).
    private var losses: String {
        var parts: [String] = []
        if !offline.pending.list.isEmpty { parts.append(String(localized: "Bivouacs et POI pas encore envoyés, qui seront perdus : \(offline.pending.list.count).")) }
        if !offline.edits.list.isEmpty { parts.append(String(localized: "Modifications de bivouacs et POI pas encore envoyées, qui seront perdues : \(offline.edits.list.count).")) }
        if unsaved > 0 { parts.append(String(localized: "Randonnées dont les dernières modifications ne sont pas enregistrées, qui seront perdues : \(unsaved).")) }
        if !offline.entries.isEmpty { parts.append(String(localized: "Randonnées enregistrées qui seront effacées de l'appareil : \(offline.entries.count).")) }
        return parts.joined(separator: " ")
    }

    private var verification: some View {
        Section {
            Label("Votre adresse e-mail n'est pas encore vérifiée : ouvrez le lien reçu par e-mail. Sans cela, vous ne pourrez pas réinitialiser votre mot de passe.", systemImage: "envelope.badge")
            if let verificationMessage {
                Text(verificationMessage)
            } else {
                Button("Renvoyer le lien") {
                    Task {
                        do {
                            try await session.guarded { try await $0.resendVerification(language: Language.current) }
                            verificationMessage = String(localized: "Un nouveau lien de confirmation a été envoyé.")
                        } catch {
                            verificationMessage = message(for: error)
                        }
                    }
                }
            }
        }
    }

    private func load() async {
        problem = nil
        await admin?.loadRequests()
        do {
            summary = try await session.guarded { try await $0.accountSummary() }
            try await session.refreshUser() // l'adresse a pu être vérifiée entre-temps
        } catch is CancellationError {
        } catch {
            if summary == nil { problem = message(for: error) }
        }
    }
}

/// Chiffres d'un compte : le mien, ou celui d'un autre pour l'administrateur.
struct AccountFigures: View {
    let summary: AccountSummary
    let isMine: Bool

    var body: some View {
        Section(isMine ? "Mes randonnées" : "Ses randonnées") {
            LabeledContent("Publiques", value: summary.hikes.public.formatted())
            LabeledContent("Privées", value: summary.hikes.private.formatted())
            LabeledContent("Distance totale", value: Figures.km(summary.hikes.distance))
            LabeledContent("Dénivelé positif total", value: Figures.meters(summary.hikes.ascent))
        }
        Section(isMine ? "Mes bivouacs et POI" : "Ses bivouacs et POI") {
            LabeledContent("Bivouacs", value: summary.bivouacs.formatted())
            LabeledContent("POI", value: summary.pois.formatted())
            if summary.pending > 0 { LabeledContent("Pas encore publics", value: summary.pending.formatted()) }
        }
        Section("Communauté") {
            LabeledContent("Favoris", value: summary.favorites.formatted())
            LabeledContent("Avis écrits", value: summary.reviews.formatted())
        }
    }
}
