import SwiftUI
import TraceoKit

/// Paramètres (ADM-16, ADM-13) : enregistrés dès qu'ils changent ; une valeur refusée laisse l'ancienne.
struct AdminSettings: View {
    private struct Status: Equatable { let text: String; let isProblem: Bool }
    private struct Shortening: Equatable { let key: AppSettings.Key; let value: Int }

    @Environment(Session.self) private var session
    @State private var app: AppSettings?
    @State private var routing: RoutingSettings?
    @State private var standard: RoutingSettings?
    @State private var problem: String?
    @State private var isSaving = false
    @State private var status: [String: Status] = [:]
    @State private var shortening: Shortening?
    /// Change quand une saisie est abandonnée : le champ reprend la valeur enregistrée.
    @State private var resets = 0

    var body: some View {
        Form {
            if let problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle")
                    Button("Réessayer") { Task { await load() } }
                }
            }
            if let app { general(app) }
            if let routing, let standard { engine(routing, standard) }
        }
        .disabled(isSaving)
        .overlay { if app == nil, problem == nil { ProgressView() } }
        .navigationTitle("Paramètres")
        .navigationBarTitleDisplayMode(.inline)
        .task { if app == nil { await load() } }
        .confirmationDialog(question, isPresented: Binding { shortening != nil } set: { if !$0 { shortening = nil; resets += 1 } }, titleVisibility: .visible, presenting: shortening) { change in
            Button("Réduire", role: .destructive) { save(change.key, change.value) }
        } message: { change in
            Text(change.key == .placeDelayHours
                ? "Des bivouacs et POI pas encore publics peuvent le devenir aussitôt. C'est définitif."
                : "Les logs plus anciens seront effacés dans la minute. C'est définitif.")
        }
    }

    private var question: LocalizedStringKey {
        guard let shortening else { return "" }
        return shortening.key == .placeDelayHours ? "Réduire l'attente à \(shortening.value) h ?" : "Réduire la conservation des logs à \(shortening.value) j ?"
    }

    // MARK: Paramètres généraux

    @ViewBuilder private func general(_ app: AppSettings) -> some View {
        let delay = app.limits.placeDelayHours, retention = app.limits.logRetentionDays
        Section {
            NumberSetting(title: "Attente avant de rendre public un bivouac ou un POI (heures)", value: Double(app.settings.placeDelayHours), standard: Double(app.defaults.placeDelayHours), resets: resets) {
                change(.placeDelayHours, to: $0, from: app.settings.placeDelayHours, delay)
            }
        } header: {
            Text("Bivouacs et POI")
        } footer: {
            footer("De \(delay.min) h à \(delay.max) h, comptées depuis la création. Un point déjà public le reste ; s'il est plus court, le nouveau délai peut en rendre d'autres publics aussitôt.", AppSettings.Key.placeDelayHours.rawValue)
        }
        Section {
            NumberSetting(title: "Durée de conservation des logs (jours)", value: Double(app.settings.logRetentionDays), standard: Double(app.defaults.logRetentionDays), resets: resets) {
                change(.logRetentionDays, to: $0, from: app.settings.logRetentionDays, retention)
            }
        } header: {
            Text("Logs")
        } footer: {
            footer("De \(retention.min) à \(retention.max) jours. Les logs plus anciens sont effacés automatiquement. La politique de confidentialité affiche la durée en vigueur.", AppSettings.Key.logRetentionDays.rawValue)
        }
    }

    private func change(_ key: AppSettings.Key, to value: Double?, from former: Int, _ limit: AppSettings.Limits.Limit) {
        guard let value, let whole = Int(exactly: value), (limit.min...limit.max).contains(whole) else {
            return refuse(key.rawValue, String(localized: "Entrez un nombre entier, de \(limit.min) à \(limit.max)."))
        }
        guard whole != former else { return }
        if whole < former { shortening = Shortening(key: key, value: whole) } else { save(key, whole) }
    }

    private func save(_ key: AppSettings.Key, _ value: Int) {
        perform(key.rawValue) { app = try await session.guarded { try await $0.setAppSetting(key, to: value) } }
    }

    // MARK: Calcul d'itinéraire

    @ViewBuilder private func engine(_ routing: RoutingSettings, _ standard: RoutingSettings) -> some View {
        Section {
            NumberSetting(title: "Préférence pour les itinéraires balisés", value: routing.hikingRoutesPreference, standard: standard.hikingRoutesPreference, resets: resets) { value in
                guard let value, RoutingSettings.preferences.contains(value) else { return refuse(engineKey, String(localized: "Entrez un nombre de 0,1 à 2.")) }
                change { $0.hikingRoutesPreference = (value * 100).rounded() / 100 }
            }
            difficulty("Difficulté maximale (échelle SAC)", \.difficultyLimit)
            difficulty("Difficulté préférée (échelle SAC)", \.preferredDifficulty)
        } header: {
            Text("BRouter (calcul d'itinéraire)")
        } footer: {
            Text("Préférence de 0,1 à 2 : plus la valeur est haute, plus les chemins hors itinéraires balisés sont évités. Difficulté 0 : aucun sentier classé SAC ; 1 à 6 : T1 (randonnée) à T6 (alpinisme difficile).")
        }
        Section {
            option("Préférer peu de dénivelé", \.avoidsClimbs)
            option("Préférer un itinéraire calme", \.isQuiet)
            option("Préférer longer rivières et lacs", \.followsRivers)
            option("Préférer forêts et espaces verts", \.followsForests)
            option("Éviter les villes", \.avoidsTowns)
            option("Éviter les chemins boueux (temps humide)", \.avoidsMud)
            option("Autoriser les escaliers", \.allowsSteps)
            option("Autoriser les ferries", \.allowsFerries)
        } footer: {
            footer("Valables pour tous les utilisateurs, dès le calcul suivant. Les traces déjà calculées ne changent pas.", engineKey)
        }
    }

    private let engineKey = "routing"

    private func difficulty(_ title: LocalizedStringKey, _ field: WritableKeyPath<RoutingSettings, Int>) -> some View {
        Picker(selection: Binding { routing?[keyPath: field] ?? 0 } set: { value in change { $0[keyPath: field] = value } }) {
            ForEach(RoutingSettings.difficulties, id: \.self) { Text($0.formatted()) }
        } label: {
            Text(title)
            Text("défaut : \((standard?[keyPath: field] ?? 0).formatted())")
        }
    }

    private func option(_ title: LocalizedStringKey, _ field: WritableKeyPath<RoutingSettings, Bool>) -> some View {
        Toggle(isOn: Binding { routing?[keyPath: field] ?? false } set: { value in change { $0[keyPath: field] = value } }) {
            Text(title)
            Text("défaut : \(standard?[keyPath: field] == true ? String(localized: "Oui") : String(localized: "Non"))")
        }
    }

    private func change(_ edit: (inout RoutingSettings) -> Void) {
        guard let former = routing else { return }
        var wanted = former
        edit(&wanted)
        guard wanted != former else { return }
        guard wanted.isValid else { return refuse(engineKey, String(localized: "La difficulté préférée ne peut pas dépasser la difficulté maximale.")) }
        routing = wanted
        let sent = wanted
        perform(engineKey) {
            do { routing = try await session.guarded { try await $0.setRoutingSettings(sent) } } catch { routing = former; throw error }
        }
    }

    // MARK: Enregistrer

    private func perform(_ key: String, _ request: @escaping () async throws -> Void) {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await request()
                show(Status(text: String(localized: "Enregistré."), isProblem: false), key)
            } catch {
                refuse(key, message(for: error))
            }
        }
    }

    private func refuse(_ key: String, _ reason: String) {
        show(Status(text: "\(reason) \(String(localized: "La valeur précédente est gardée."))", isProblem: true), key)
        resets += 1
    }

    private func show(_ new: Status, _ key: String) {
        status = [key: new]
        AccessibilityNotification.Announcement(new.text).post()
    }

    private func footer(_ text: LocalizedStringKey, _ key: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let status = status[key] {
                Label(status.text, systemImage: status.isProblem ? "exclamationmark.triangle" : "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(status.isProblem ? Color.red : Color.accentColor)
            }
            Text(text)
        }
    }

    private func load() async {
        problem = nil
        do {
            async let app = session.guarded { try await $0.appSettings() }
            async let routing = session.guarded { try await $0.routingSettings() }
            let answers = try await (app, routing)
            (self.app, self.routing, standard) = (answers.0, answers.1.settings, answers.1.defaults)
        } catch {
            if !Task.isCancelled { problem = message(for: error) }
        }
    }
}

/// Nombre enregistré en quittant le champ ou par « Terminé ».
private struct NumberSetting: View {
    let title: LocalizedStringKey
    let value: Double
    let standard: Double
    let resets: Int
    /// `nil` : illisible.
    let submit: (Double?) -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        LabeledContent {
            TextField("–", text: $text)
                .keyboardType(.numbersAndPunctuation)
                .submitLabel(.done)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 90)
                .focused($isFocused)
                .accessibilityLabel(title)
        } label: {
            Text(title)
            Text("défaut : \(written(standard))")
        }
        .onAppear { text = written(value) }
        .onChange(of: value) { text = written(value) }
        .onChange(of: resets) { text = written(value) }
        .onChange(of: isFocused) {
            guard !isFocused, text != written(value) else { return }
            submit(Double(text.trimmed.replacing(",", with: ".")))
        }
    }

    private func written(_ value: Double) -> String { value.formatted(.number.grouping(.never).precision(.fractionLength(0...2))) }
}
