import SwiftUI
import TraceoKit

/// Randonnée à enregistrer sur l'appareil.
struct OfflineRequest: Identifiable {
    let id: String
    let title: String
    /// Demandé par « Suivre » : la suivre ensuite, enregistrée ou non.
    var follow: (() -> Void)?
}

/// Enregistrement, mise à jour ou retrait d'une randonnée gardée sur l'appareil (C-02 à C-04).
struct OfflineSheet: View {
    private enum Step {
        case loading, saved
        case ask(OfflineSummary)
        case running(Double)
        case more, done
        case failed(String)
    }

    let request: OfflineRequest
    let library: OfflineLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.loading
    @State private var estimate = 0
    @State private var withPhotos = false
    @State private var work: Task<Void, Never>?
    @State private var isRemovalAsked = false

    private var entry: OfflineLibrary.Entry? { library.entry(request.id) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer", systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(isRunning)
        .task { await start() }
        .onDisappear { work?.cancel() }
        .confirmationDialog("Retirer « \(request.title) » de l'appareil ?", isPresented: $isRemovalAsked, titleVisibility: .visible) {
            Button("Retirer de l'appareil", role: .destructive) {
                Task { await library.remove(request.id) }
                dismiss()
            }
        } message: {
            Text("Elle ne sera plus disponible sans réseau. La randonnée elle-même n'est pas supprimée.")
        }
    }

    private var isRunning: Bool { if case .running = step { true } else { false } }

    private var title: String {
        switch step {
        case .loading: String(localized: "« \(request.title) » hors ligne")
        case .ask: String(localized: "Enregistrer « \(request.title) » pour la suivre sans réseau ?")
        case .running: String(localized: "Téléchargement de « \(request.title) »")
        case .more: String(localized: "« \(request.title) » : encore un téléchargement")
        case .saved, .done: String(localized: "« \(request.title) » est prête hors ligne")
        case .failed: String(localized: "« \(request.title) » n'est pas prête")
        }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .loading:
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            withoutSaving
        case .saved:
            if let pack = entry?.pack, let date = pack.savedAt?.formatted(date: .numeric, time: .shortened) {
                Text("Enregistrée le \(date), \(Figures.bytes(entry?.bytes ?? 0)).")
                note(pack.isChanged ? "La randonnée a été modifiée depuis : mettez-la à jour." : "Tous les fichiers sont là. Mettez-la à jour avant le départ pour avoir les derniers bivouacs et POI.")
            }
            main("Mettre à jour", "arrow.clockwise") { work = Task { await ask() } }
            if request.follow != nil { withoutSaving } else {
                Button("Retirer de l'appareil", role: .destructive) { isRemovalAsked = true }.frame(maxWidth: .infinity, minHeight: 44)
            }
        case .ask(let summary):
            Text("La carte de la zone, la trace, les étapes, les bivouacs et les POI : environ \(Figures.bytes(summary.estimatedBytes)).")
            if summary.photoCount > 0 {
                Toggle("Avec les photos des bivouacs et POI (\(summary.photoCount), \(Figures.bytes(summary.photoBytes)))", isOn: $withPhotos)
            }
            if summary.downloadCount > 1 { note("La zone est grande : il faudra environ \(summary.downloadCount) téléchargements, à lancer l'un après l'autre.") }
            else if entry?.isPartial == true { note("Un téléchargement a déjà commencé : seul ce qui manque sera demandé.") }
            else { note("À faire la veille du départ, en Wi-Fi de préférence.") }
            main(entry?.isPartial == true ? "Continuer le téléchargement" : "Enregistrer sur l'appareil", "arrow.down.to.line") { run() }
            withoutSaving
        case .running(let progress):
            ProgressView(value: progress) { Text(progress.formatted(.percent.precision(.fractionLength(0)))).font(.headline.monospacedDigit()) }
            note("Gardez Traceo ouvert à l'écran. Fermer cette fenêtre met le téléchargement en pause.")
        case .more:
            Text("Le service de cartes limite chaque téléchargement. Ce qui est arrivé est gardé : continuez pour prendre la suite.")
            main("Continuer le téléchargement", "arrow.down.to.line") { run() }
            withoutSaving
        case .done:
            Label("Tout est sur l'appareil (\(Figures.bytes(entry?.bytes ?? 0))) et vérifié.", systemImage: "checkmark.circle.fill")
            note("Avant de partir, ouvrez une fois Traceo en mode avion pour vous en assurer.")
            if request.follow != nil { main("Suivre cette randonnée", "figure.hiking") { follow() } } else { main("Terminé", "checkmark") { dismiss() } }
        case .failed(let problem):
            Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            if entry?.isPartial == true { note("Ce qui est déjà arrivé est gardé.") }
            main(entry?.isPartial == true ? "Continuer le téléchargement" : "Réessayer", "arrow.clockwise") { work = Task { await ask() } }
            withoutSaving
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View { Text(text).font(.subheadline).foregroundStyle(.secondary) }

    private func main(_ title: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).bold().frame(maxWidth: .infinity, minHeight: 32) }.buttonStyle(.glassProminent)
    }

    @ViewBuilder private var withoutSaving: some View {
        if request.follow != nil { Button("Suivre sans enregistrer") { follow() }.frame(maxWidth: .infinity, minHeight: 44) }
    }

    private func follow() {
        dismiss()
        request.follow?()
    }

    // MARK: Déroulement

    private func start() async {
        await library.check()
        guard case .loading = step, !Task.isCancelled else { return }
        withPhotos = entry?.packs.contains { $0.withPhotos } ?? false
        if entry?.pack.status == .ready { step = .saved } else { await ask() }
    }

    private func ask() async {
        step = .loading
        do {
            let summary = try await library.summary(request.id)
            guard !Task.isCancelled else { return }
            estimate = summary.estimatedBytes + (withPhotos ? summary.photoBytes : 0)
            step = .ask(summary)
        } catch {
            if !Task.isCancelled { step = .failed(message(for: error)) }
        }
    }

    private func run() {
        step = .running(0)
        work = Task {
            do {
                let outcome = try await library.download(request.id, estimate: estimate, withPhotos: withPhotos) { progress in
                    if isRunning { step = .running(progress) }
                }
                step = outcome == .ready ? .done : .more
            } catch {
                if !Task.isCancelled { step = .failed(text(error)) }
            }
        }
    }

    private func text(_ error: any Error) -> String {
        switch error {
        case OfflineLibrary.Failure.space: String(localized: "Il n'y a plus assez de place sur l'appareil.")
        case OfflineLibrary.Failure.network: String(localized: "Le réseau est coupé.")
        case OfflineLibrary.Failure.map: String(localized: "Le service de cartes (OpenFreeMap) ne répond pas. Réessayez plus tard.")
        case is OfflineLibrary.Failure: String(localized: "Le téléchargement s'est arrêté. Réessayez.")
        default: message(for: error)
        }
    }
}

/// Onglet « Hors ligne » de « Mes enregistrements » : sans réseau, en toucher une la suit (C-21).
struct OfflineSections: View {
    let library: OfflineLibrary
    let search: String
    let open: (OfflineLibrary.Entry) -> Void
    @Environment(Session.self) private var session
    @Binding var request: OfflineRequest?
    @Binding var removed: OfflineLibrary.Entry?

    private var isOnline: Bool { session.connection.isOnline }
    private var shown: [OfflineLibrary.Entry] {
        let text = search.trimmingCharacters(in: .whitespaces)
        return library.entries.filter { text.isEmpty || $0.pack.title.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    var body: some View {
        if !isOnline {
            Section { Label("Sans réseau, touchez une randonnée enregistrée pour la suivre. Le reste revient tout seul avec le réseau.", systemImage: "wifi.slash").font(.subheadline) }
        }
        if !library.pending.list.isEmpty {
            Section { Label("Bivouacs et POI en attente d'envoi : \(library.pending.list.count). Ils partiront dès que Traceo répondra.", systemImage: "arrow.up.circle").font(.subheadline) }
        }
        if !library.edits.list.isEmpty {
            Section { Label("Modifications de bivouacs et POI en attente d'envoi : \(library.edits.list.count). Elles partiront dès que Traceo répondra.", systemImage: "arrow.up.circle").font(.subheadline) }
        }
        Section {
            ForEach(shown) { row($0) }
        } footer: {
            if !library.entries.isEmpty { Text("Espace utilisé : \(Figures.bytes(library.entries.reduce(0) { $0 + $1.bytes }))") }
        }
    }

    private func row(_ entry: OfflineLibrary.Entry) -> some View {
        HStack(spacing: 8) {
            Button { open(entry) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.pack.title).font(.headline)
                    Text(verbatim: "\(Figures.km(entry.pack.distance)) · ↑ \(Figures.meters(entry.pack.ascent)) · \(Figures.bytes(entry.bytes))").font(.subheadline).foregroundStyle(.secondary)
                    state(entry).font(.subheadline).labelIconToTitleSpacing(6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(isOnline ? "Ouvrir sur la carte" : "Suivre cette randonnée")
            if isOnline, entry.needsDownload { update(entry).labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 44, height: 44) }
        }
        .contextMenu { update(entry); remove(entry) }
        .swipeActions { remove(entry).tint(.red) }
    }

    @ViewBuilder private func state(_ entry: OfflineLibrary.Entry) -> some View {
        if entry.pack.status != .ready {
            Label("Incomplète : à terminer avec du réseau", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
        } else if entry.pack.isChanged {
            Label("Modifiée depuis : à mettre à jour", systemImage: "arrow.clockwise.circle").foregroundStyle(.orange)
        } else {
            Label("Prête hors ligne · \(entry.pack.savedAt?.formatted(date: .numeric, time: .omitted) ?? "")", systemImage: "checkmark.circle").foregroundStyle(.green)
        }
    }

    private func update(_ entry: OfflineLibrary.Entry) -> some View {
        Button(entry.isPartial ? "Continuer le téléchargement" : "Mettre à jour", systemImage: "arrow.clockwise") { request = OfflineRequest(id: entry.id, title: entry.pack.title) }
            .disabled(!isOnline)
    }
    private func remove(_ entry: OfflineLibrary.Entry) -> some View { Button("Retirer", systemImage: "trash") { removed = entry } }
}

extension View {
    /// Feuille et confirmation de `OfflineSections` : portées par la liste, car une section les perdrait.
    func offlineActions(library: OfflineLibrary, request: Binding<OfflineRequest?>, removed: Binding<OfflineLibrary.Entry?>) -> some View {
        sheet(item: request) { OfflineSheet(request: $0, library: library) }
            .confirmationDialog("Retirer « \(removed.wrappedValue?.pack.title ?? "") » de l'appareil ?", isPresented: Binding { removed.wrappedValue != nil } set: { if !$0 { removed.wrappedValue = nil } }, titleVisibility: .visible, presenting: removed.wrappedValue) { entry in
                Button("Retirer de l'appareil", role: .destructive) { Task { await library.remove(entry.id) } }
            } message: { _ in
                Text("Elle ne sera plus disponible sans réseau. La randonnée elle-même n'est pas supprimée.")
            }
    }
}
