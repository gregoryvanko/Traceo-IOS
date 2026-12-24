import SwiftUI
import TraceoKit

/// Journal du serveur (ADM-05, ADM-06), les plus récents d'abord.
struct AdminLogs: View {
    @State var filter = LogFilter()
    @Environment(Session.self) private var session
    @State private var logs: [LogEntry] = []
    @State private var next: String?
    /// Filtre des logs affichés ; `nil` : rien de lu.
    @State private var loaded: LogFilter?
    @State private var isLoadingMore = false
    @State private var problem: String?
    @State private var isFilterShown = false

    var body: some View {
        List {
            if let problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle")
                    Button("Réessayer") { Task { await load() } }
                }
            }
            if !logs.isEmpty {
                Section {
                    ForEach(logs) { log in NavigationLink { LogDetail(log: log) } label: { LogRow(log: log) } }
                    if next != nil {
                        Button { Task { await loadMore() } } label: {
                            HStack { Text("Logs plus anciens"); if isLoadingMore { Spacer(); ProgressView() } }
                        }
                        .disabled(isLoadingMore)
                    }
                } header: {
                    Text(next == nil ? "Logs : \(logs.count)" : "Logs affichés : \(logs.count), d'autres plus anciens")
                }
            }
        }
        .overlay {
            if loaded == nil { if problem == nil { ProgressView() } }
            else if logs.isEmpty { ContentUnavailableView("Rien à afficher.", systemImage: "list.bullet.rectangle") }
        }
        .navigationTitle("Logs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Filtrer", systemImage: filter.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill") { isFilterShown = true }
        }
        .sheet(isPresented: $isFilterShown) { LogFilterSheet(filter: $filter) }
        .task(id: filter) {
            // Une adresse se tape lettre par lettre.
            // Au retour d'un détail, la liste reste où elle en était.
            guard loaded != filter else { return }
            if loaded != nil { try? await Task.sleep(for: .milliseconds(400)) }
            if !Task.isCancelled { await load() }
        }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            let filter = filter
            let page = try await session.guarded { try await $0.adminLogs(filter) }
            guard !Task.isCancelled, filter == self.filter else { return }
            (logs, next, loaded, problem) = (page.logs, page.next, filter, nil)
        } catch {
            if !Task.isCancelled { problem = message(for: error) }
        }
    }

    private func loadMore() async {
        guard let next, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let filter = filter
            let page = try await session.guarded { try await $0.adminLogs(filter, before: next) }
            guard filter == self.filter, next == self.next else { return }
            logs += page.logs
            self.next = page.next
            problem = nil
        } catch {
            problem = message(for: error)
        }
    }
}

private extension LogEntry.Kind {
    var label: LocalizedStringKey {
        switch self {
        case .request: "Appel"
        case .activity: "Activité"
        case .error: "Erreur"
        }
    }
    var color: Color {
        switch self {
        case .request: .secondary
        case .activity: .accentColor
        case .error: .red
        }
    }
}

private struct LogRow: View {
    let log: LogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(log.kind.label).fontWeight(.semibold).foregroundStyle(log.kind.color)
                if let date = log.date { Text(date.formatted(date: .numeric, time: .standard)).monospacedDigit() }
            }
            .font(.footnote)
            Text(log.summary).font(.subheadline).lineLimit(3)
            Text([log.user.map { $0.login ?? String(localized: "Utilisateur supprimé") } ?? "–", log.ip].compactMap(\.self).joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct LogDetail: View {
    let log: LogEntry

    var body: some View {
        ScrollView {
            Text(log.detail).font(.footnote.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
        .navigationTitle(log.kind.label)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LogFilterSheet: View {
    @Binding var filter: LogFilter
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var logins: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $filter.kind) {
                        Text("Tous").tag(LogEntry.Kind?.none)
                        ForEach(LogEntry.Kind.allCases, id: \.self) { Text($0.label).tag(LogEntry.Kind?.some($0)) }
                    }
                    Picker("Utilisateur", selection: $filter.author) {
                        Text("Tous").tag(LogFilter.Author.all)
                        Text("Sans utilisateur (visiteur, système)").tag(LogFilter.Author.nobody)
                        ForEach(names, id: \.self) { Text(verbatim: $0).tag(LogFilter.Author.login($0)) }
                    }
                    .pickerStyle(.navigationLink)
                    LabeledContent("Adresse IP") {
                        TextField("Toutes", text: $filter.ip)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                Section {
                    day("Du", $filter.from)
                    day("Au", $filter.to)
                }
                Section { Button("Effacer les filtres") { filter = LogFilter() }.disabled(filter.isEmpty) }
            }
            .navigationTitle("Filtrer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer", systemImage: "xmark") { dismiss() } } }
            .task { logins = (try? await session.guarded { try await $0.adminUsers() }.items.map(\.login)) ?? [] }
        }
        .presentationDetents([.medium, .large])
    }

    /// Le choix en cours reste proposé, même si la liste n'a pas pu être lue.
    private var names: [String] {
        var names = Set(logins)
        if case .login(let login) = filter.author { names.insert(login) }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    @ViewBuilder private func day(_ title: LocalizedStringKey, _ date: Binding<Date?>) -> some View {
        Toggle(title, isOn: Binding { date.wrappedValue != nil } set: { date.wrappedValue = $0 ? .now : nil })
        if date.wrappedValue != nil {
            DatePicker("Jour", selection: Binding { date.wrappedValue ?? .now } set: { date.wrappedValue = $0 }, in: ...Date.now, displayedComponents: .date)
        }
    }
}
