import SwiftUI
import TraceoKit

/// Paramètres (ADM-16, ADM-13) : enregistrés dès qu'ils changent ; une valeur refusée laisse l'ancienne.
struct AdminSettings: View {
    private struct Shortening: Equatable { let key: AppSettings.Key; let value: Int }

    @Environment(Session.self) private var session
    @State private var app: AppSettings?
    @State private var routing: RoutingSettings?
    @State private var standard: RoutingSettings?
    @State private var problem: String?
    @State private var isSaving = false
    @State private var status: [String: SettingStatus] = [:]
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
            whole("Attente avant publication", .placeDelayHours, unit: "h", app.settings.placeDelayHours, standard: app.defaults.placeDelayHours, delay)
        } header: {
            Text("Bivouacs et POI")
        } footer: {
            Text("De \(delay.min) h à \(delay.max) h, comptées depuis la création. Un point déjà public le reste ; s'il est plus court, le nouveau délai peut en rendre d'autres publics aussitôt.")
        }
        Section {
            whole("Durée de conservation", .logRetentionDays, unit: String(localized: "j"), app.settings.logRetentionDays, standard: app.defaults.logRetentionDays, retention)
        } header: {
            Text("Logs")
        } footer: {
            Text("De \(retention.min) à \(retention.max) jours. Les logs plus anciens sont effacés automatiquement. La politique de confidentialité affiche la durée en vigueur.")
        }
    }

    private func whole(_ title: LocalizedStringKey, _ key: AppSettings.Key, unit: String, _ value: Int, standard: Int, _ limit: AppSettings.Limits.Limit) -> some View {
        SettingRow(title: title, status: status[key.rawValue], standard: value == standard ? nil : "\(standard.formatted()) \(unit)") {
            change(key, to: Double(standard), from: value, limit)
        } control: {
            NumberField(title: title, unit: unit, value: Double(value), resets: resets) { change(key, to: $0, from: value, limit) }
        }
    }

    private func change(_ key: AppSettings.Key, to value: Double?, from former: Int, _ limit: AppSettings.Limits.Limit) {
        guard let value, let whole = Int(exactly: value), (limit.min...limit.max).contains(whole) else {
            return refuse(key.rawValue, String(localized: "Entrez un nombre entier, de \(limit.min) à \(limit.max)."))
        }
        status = [:]
        guard whole != former else { return }
        if whole < former { shortening = Shortening(key: key, value: whole) } else { save(key, whole) }
    }

    private func save(_ key: AppSettings.Key, _ value: Int) {
        perform(key.rawValue) { app = try await session.guarded { try await $0.setAppSetting(key, to: value) } }
    }

    // MARK: Calcul d'itinéraire

    @ViewBuilder private func engine(_ routing: RoutingSettings, _ standard: RoutingSettings) -> some View {
        Section {
            SettingRow(title: "Préférence pour les itinéraires balisés", status: status[preferenceKey],
                       standard: routing.hikingRoutesPreference == standard.hikingRoutesPreference ? nil : NumberField.written(standard.hikingRoutesPreference)) {
                change(preferenceKey) { $0.hikingRoutesPreference = standard.hikingRoutesPreference }
            } control: {
                NumberField(title: "Préférence pour les itinéraires balisés", value: routing.hikingRoutesPreference, resets: resets) { value in
                    guard let value, RoutingSettings.preferences.contains(value) else { return refuse(preferenceKey, String(localized: "Entrez un nombre de 0,1 à 2.")) }
                    change(preferenceKey) { $0.hikingRoutesPreference = (value * 100).rounded() / 100 }
                }
            }
        } header: {
            Text("BRouter (calcul d'itinéraire)")
        } footer: {
            Text("De 0,1 à 2 : plus la valeur est haute, plus les chemins hors itinéraires balisés sont évités.")
        }
        Section {
            difficulty("Difficulté maximale", "difficultyLimit", \.difficultyLimit, routing, standard)
            difficulty("Difficulté préférée", "preferredDifficulty", \.preferredDifficulty, routing, standard)
        } header: {
            Text("Difficulté des sentiers (échelle SAC)")
        } footer: {
            Text("De T1 (randonnée) à T6 (alpinisme difficile). « Aucune » : aucun sentier classé SAC.")
        }
        Section {
            option("Préférer peu de dénivelé", "avoidsClimbs", \.avoidsClimbs, routing, standard)
            option("Préférer un itinéraire calme", "isQuiet", \.isQuiet, routing, standard)
            option("Préférer longer rivières et lacs", "followsRivers", \.followsRivers, routing, standard)
            option("Préférer forêts et espaces verts", "followsForests", \.followsForests, routing, standard)
            option("Éviter les villes", "avoidsTowns", \.avoidsTowns, routing, standard)
            option("Éviter les chemins boueux (temps humide)", "avoidsMud", \.avoidsMud, routing, standard)
            option("Autoriser les escaliers", "allowsSteps", \.allowsSteps, routing, standard)
            option("Autoriser les ferries", "allowsFerries", \.allowsFerries, routing, standard)
        } header: {
            Text("Choix des chemins")
        } footer: {
            Text("Les réglages de BRouter valent pour tous les utilisateurs, dès le calcul suivant. Les traces déjà calculées ne changent pas.")
        }
    }

    private let preferenceKey = "hikingRoutesPreference"

    private func difficulty(_ title: LocalizedStringKey, _ key: String, _ field: WritableKeyPath<RoutingSettings, Int>, _ routing: RoutingSettings, _ standard: RoutingSettings) -> some View {
        let usual = standard[keyPath: field]
        return SettingRow(title: title, status: status[key], standard: routing[keyPath: field] == usual ? nil : grade(usual)) {
            change(key) { $0[keyPath: field] = usual }
        } control: {
            Picker(title, selection: Binding { routing[keyPath: field] } set: { value in change(key) { $0[keyPath: field] = value } }) {
                ForEach(RoutingSettings.difficulties, id: \.self) { Text(grade($0)) }
            }
            .labelsHidden()
            .tint(.accentColor)
        }
    }

    private func grade(_ difficulty: Int) -> String { difficulty == 0 ? String(localized: "Aucune") : "T\(difficulty)" }

    private func option(_ title: LocalizedStringKey, _ key: String, _ field: WritableKeyPath<RoutingSettings, Bool>, _ routing: RoutingSettings, _ standard: RoutingSettings) -> some View {
        let usual = standard[keyPath: field]
        return SettingRow(title: title, status: status[key], standard: routing[keyPath: field] == usual ? nil : usual ? String(localized: "Oui") : String(localized: "Non")) {
            change(key) { $0[keyPath: field] = usual }
        } control: {
            Toggle(title, isOn: Binding { routing[keyPath: field] } set: { value in change(key) { $0[keyPath: field] = value } })
                .labelsHidden()
        }
    }

    private func change(_ key: String, _ edit: (inout RoutingSettings) -> Void) {
        guard let former = routing else { return }
        var wanted = former
        edit(&wanted)
        guard wanted != former else { return }
        guard wanted.isValid else { return refuse(key, String(localized: "La difficulté préférée ne peut pas dépasser la difficulté maximale.")) }
        routing = wanted
        let sent = wanted
        perform(key) {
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
                show(SettingStatus(text: String(localized: "Enregistré."), isProblem: false), key)
            } catch {
                refuse(key, message(for: error))
            }
        }
    }

    private func refuse(_ key: String, _ reason: String) {
        show(SettingStatus(text: "\(reason) \(String(localized: "La valeur précédente est gardée."))", isProblem: true), key)
        resets += 1
    }

    private func show(_ new: SettingStatus, _ key: String) {
        status = [key: new]
        AccessibilityNotification.Announcement(new.text).post()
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

private struct SettingStatus: Equatable { let text: String; let isProblem: Bool }

/// Un réglage : son nom à gauche, sa valeur à droite ; dessous, le résultat du dernier changement et le retour à la valeur par défaut.
private struct SettingRow<Control: View>: View {
    let title: LocalizedStringKey
    let status: SettingStatus?
    /// `nil` : le réglage a déjà sa valeur par défaut.
    let standard: String?
    let restore: () -> Void
    @ViewBuilder let control: Control
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                // Le nom est déjà lu avec la valeur.
                Text(title)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                control
            }
            if let status {
                Label(status.text, systemImage: status.isProblem ? "exclamationmark.triangle" : "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(status.isProblem ? Color.red : Color.accentColor)
            }
            if let standard {
                Button(action: restore) { Label("Rétablir la valeur par défaut : \(standard)", systemImage: "arrow.counterclockwise") }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
            }
        }
    }
}

/// Nombre dans un cadre, enregistré en quittant le champ ou par « Terminé ».
private struct NumberField: View {
    let title: LocalizedStringKey
    var unit: String?
    let value: Double
    let resets: Int
    /// `nil` : illisible.
    let submit: (Double?) -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool
    @ScaledMetric private var width = 44.0

    var body: some View {
        HStack(spacing: 6) {
            TextField("–", text: $text)
                .keyboardType(.numbersAndPunctuation)
                .submitLabel(.done)
                .multilineTextAlignment(.trailing)
                .fontWeight(.semibold)
                .monospacedDigit()
                .frame(width: width)
                .focused($isFocused)
                .accessibilityLabel(title)
                .accessibilityHint(unit ?? "")
            if let unit { Text(unit).foregroundStyle(.secondary).accessibilityHidden(true) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: isFocused ? 2 : 0) }
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        .onAppear { text = Self.written(value) }
        .onChange(of: value) { text = Self.written(value) }
        .onChange(of: resets) { text = Self.written(value) }
        .task(id: isFocused) {
            // Tout le nombre est sélectionné, une fois le curseur posé par le toucher : taper le remplace.
            guard isFocused, (try? await Task.sleep(for: .milliseconds(100))) != nil else { return }
            UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
        }
        .onChange(of: isFocused) {
            guard !isFocused, text != Self.written(value) else { return }
            submit(Double(text.trimmed.replacing(",", with: ".")))
        }
    }

    static func written(_ value: Double) -> String { value.formatted(.number.grouping(.never).precision(.fractionLength(0...2))) }
}
