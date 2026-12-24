import SwiftUI
import TraceoKit
import UIKit

/// A-64 : toute la randonnée, en trois formats, ou une seule étape ; puis la feuille de partage d'iOS.
struct GPXExportSheet: View {
    private struct SharedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    let id: String
    let title: String
    /// Vide : la randonnée n'est pas encore ouverte, on ne propose pas d'étape seule.
    let stages: [Stage]
    @Environment(Session.self) private var session
    @Environment(OfflineLibrary.self) private var offline
    @Environment(\.dismiss) private var dismiss
    @State private var format = GPXFormat.tracks
    @State private var stage: Int?
    @State private var isWorking = false
    @State private var problem: String?
    @State private var file: SharedFile?

    var body: some View {
        NavigationStack {
            Form {
                if stages.count > 1 {
                    Picker("Contenu", selection: $stage) {
                        Text("Toute la randonnée").tag(Int?.none)
                        ForEach(stages) { Text($0.displayName).tag(Int?.some($0.index)) }
                    }
                }
                if stage == nil {
                    Picker("Format", selection: $format) {
                        Text("Une trace par jour (conseillé)").tag(GPXFormat.tracks)
                        Text("Une seule trace, un segment par jour").tag(GPXFormat.segments)
                        // L'archive vient du serveur (C-14).
                        if session.connection.isOnline { Text("Un fichier par jour (archive ZIP)").tag(GPXFormat.files) }
                    }
                    .pickerStyle(.inline)
                }
                Section {
                    Button { export() } label: {
                        HStack {
                            Label("Exporter", systemImage: "square.and.arrow.up")
                            if isWorking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isWorking)
                } header: {
                    EmptyView()
                } footer: {
                    if let problem { Text(problem).foregroundStyle(.red) }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer", systemImage: "xmark") { dismiss() } } }
            .sheet(item: $file) { shared in
                ShareSheet(url: shared.url) { file = nil }.presentationDetents([.medium, .large])
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// Du serveur ; sans réseau, fait d'après la copie de l'appareil (C-14). `nil` : pas de copie.
    private func fetch(_ id: String, _ format: GPXFormat, _ stage: Int?) async throws -> DownloadedFile? {
        if session.connection.isOnline {
            do {
                return try await session.guarded { try await $0.exportGPX(ofHike: id, format: format, stage: stage, language: Language.current) }
            } catch APIError.network where offline.entry(id) != nil {}
        }
        guard let pack = offline.entry(id)?.pack, let (plan, places) = await offline.plan(pack) else { return nil }
        return GPXExport.file(OpenedHike(plan.hike), places: places, format: format, stage: stage, language: Language.current)
    }

    private func export() {
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do {
                let (id, format, stage) = (id, format, stage)
                guard let answer = try await fetch(id, format, stage) else { return problem = String(localized: "Sans réseau, seule une randonnée enregistrée sur l'appareil peut être exportée.") }
                // Un seul export gardé à la fois ; iOS vide ce dossier de lui-même.
                let folder = URL.temporaryDirectory.appending(path: "export", directoryHint: .isDirectory)
                try? FileManager.default.removeItem(at: folder)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appending(path: answer.name)
                try answer.data.write(to: url, options: .completeFileProtection)
                file = SharedFile(url: url)
            } catch {
                problem = message(for: error)
            }
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    let onEnd: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onEnd() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
