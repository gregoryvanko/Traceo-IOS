import SwiftUI
import TraceoKit

struct AccountScreen: View {
    let user: User
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @State private var summary: AccountSummary?
    @State private var problem: String?
    @State private var verificationMessage: String?
    @State private var isConfirmingLogOut = false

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
                    if let month = summary.flatMap({ Self.month($0.since) }) {
                        LabeledContent("Inscription", value: month.formatted(.dateTime.month(.wide).year()))
                    }
                }
                if user.needsEmailVerification { verification }
                if let summary { figures(summary) } else if let problem {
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
                Section {
                    Button("Se déconnecter", role: .destructive) { isConfirmingLogOut = true }
                        .confirmationDialog("Se déconnecter ?", isPresented: $isConfirmingLogOut, titleVisibility: .visible) {
                            Button("Se déconnecter", role: .destructive) { Task { await session.logOut() } }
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

    @ViewBuilder private func figures(_ summary: AccountSummary) -> some View {
        Section("Mes randonnées") {
            LabeledContent("Publiques", value: summary.hikes.public.formatted())
            LabeledContent("Privées", value: summary.hikes.private.formatted())
            LabeledContent("Distance totale", value: "\((summary.hikes.distance / 1000).formatted(.number.precision(.fractionLength(0...1)))) km")
            LabeledContent("Dénivelé positif total", value: "\(summary.hikes.ascent.formatted(.number.precision(.fractionLength(0)))) m")
        }
        Section("Mes bivouacs et POI") {
            LabeledContent("Bivouacs", value: summary.bivouacs.formatted())
            LabeledContent("POI", value: summary.pois.formatted())
            if summary.pending > 0 { LabeledContent("Pas encore publics", value: summary.pending.formatted()) }
        }
        Section("Communauté") {
            LabeledContent("Favoris", value: summary.favorites.formatted())
            LabeledContent("Avis écrits", value: summary.reviews.formatted())
        }
    }

    private func load() async {
        problem = nil
        do {
            summary = try await session.guarded { try await $0.accountSummary() }
            try await session.refreshUser() // l'adresse a pu être vérifiée entre-temps
        } catch is CancellationError {
        } catch {
            if summary == nil { problem = message(for: error) }
        }
    }

    private static func month(_ text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: 15))
    }
}
