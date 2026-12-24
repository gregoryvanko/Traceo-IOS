import SwiftUI
import TraceoKit

/// « Mes données » (T-07) : tout exporter, ou tout supprimer.
struct AccountDataSection: View {
    let user: User
    @Environment(Session.self) private var session
    @State private var isExporting = false
    @State private var problem: String?
    @State private var file: SharedFile?
    @State private var isDeletionShown = false

    var body: some View {
        Section {
            Button { export() } label: {
                HStack {
                    Text("Exporter mes données")
                    if isExporting { Spacer(); ProgressView().accessibilityLabel("Préparation de l'archive…") }
                }
            }
            .disabled(isExporting)
            .sharing($file)
            if let problem { Text(problem).foregroundStyle(.red) }
        } header: {
            Text("Mes données")
        } footer: {
            Text("Une archive ZIP avec vos données (JSON, avis et favoris compris), vos randonnées en GPX et les photos de vos bivouacs et POI.")
        }
        Section {
            if !user.isAdmin {
                Button("Supprimer mon compte", role: .destructive) { isDeletionShown = true }
                    .sheet(isPresented: $isDeletionShown) { AccountDeletionSheet(user: user) }
            }
        } footer: {
            if user.isAdmin { Text("Le compte administrateur ne peut pas être supprimé : il est défini dans la configuration du serveur.") }
        }
    }

    private func export() {
        isExporting = true
        problem = nil
        Task {
            defer { isExporting = false }
            do {
                file = try SharedFile(try await session.guarded { try await $0.exportAccount(language: Language.current) })
            } catch {
                problem = message(for: error)
            }
        }
    }
}

/// Ce qui part, ce qui reste, puis le pseudo retapé.
private struct AccountDeletionSheet: View {
    let user: User
    @Environment(Session.self) private var session
    @Environment(OfflineLibrary.self) private var offline
    @Environment(\.dismiss) private var dismiss
    @State private var footprint: AccountFootprint?
    @State private var login = ""
    @State private var isWorking = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                if let problem { Section { Text(problem).foregroundStyle(.red) } }
                Section {
                    Text("Votre compte, votre profil public, vos favoris et votre journal seront supprimés, comme tout ce qui est gardé sur cet appareil. C'est définitif.")
                    if let footprint { FootprintRows(footprint: footprint) } else if problem == nil { ProgressView().frame(maxWidth: .infinity) }
                } footer: {
                    Text("Pensez à exporter vos données avant : rien ne pourra être récupéré.")
                }
                Section("Pour confirmer, tapez votre pseudo : \(user.login)") {
                    TextField("Pseudo", text: $login).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(role: .destructive) { delete() } label: {
                        HStack {
                            Label { Text("Supprimer définitivement") } icon: { Image(systemName: "trash").foregroundStyle(.red) }
                            if isWorking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isWorking || footprint == nil || login.trimmed.lowercased() != user.login.lowercased())
                }
            }
            .navigationTitle("Supprimer votre compte ?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer", systemImage: "xmark") { dismiss() } } }
            .task {
                do { footprint = try await session.guarded { try await $0.accountFootprint() } } catch { if !Task.isCancelled { problem = message(for: error) } }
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
                try await session.deleteAccount(login: login.trimmed)
                await offline.clear()
            } catch {
                problem = message(for: error)
            }
        }
    }
}

/// Partagé avec l'administration.
struct FootprintRows: View {
    let footprint: AccountFootprint

    var body: some View {
        LabeledContent("Randonnées supprimées", value: footprint.hikes.formatted())
        LabeledContent("Bivouacs et POI pas encore publics, supprimés avec leurs photos", value: (footprint.bivouacs + footprint.pois).formatted())
        LabeledContent("Avis supprimés", value: footprint.reviews.formatted())
        if footprint.keptHikes > 0 {
            LabeledContent("Randonnées publiques gardées, au nom d'« Utilisateur supprimé »", value: footprint.keptHikes.formatted())
        }
        if footprint.kept > 0 {
            LabeledContent("Bivouacs et POI communautaires gardés, avec leurs photos, au nom d'« Utilisateur supprimé »", value: footprint.kept.formatted())
        }
        if footprint.otherHikes > 0 {
            LabeledContent("Randonnées d'autres utilisateurs qui perdront un bivouac (le point y deviendra une fin d'étape)", value: footprint.otherHikes.formatted())
        }
    }
}
