import SwiftUI
import TraceoKit
import UniformTypeIdentifiers

/// Import d'un fichier GPX (A-60 à A-63, A-67), lancé par un bouton ou par « Ouvrir avec Traceo ».
@Observable final class GPXImporter {
    struct File { let name: String; let data: Data }
    struct Choice: Identifiable { let id = UUID(); let file: File; let tracks: [GPXTrack]; let hike: String? }

    var isPickerShown = false
    var choice: Choice?
    var problem: String?
    private(set) var isWorking = false
    /// Randonnée à laquelle ajouter une étape ; `nil` : nouvelle randonnée.
    @ObservationIgnored private var target: String?
    @ObservationIgnored private let session: Session
    @ObservationIgnored private let map: MapModel
    /// Limite du serveur.
    private static let maxBytes = 25_000_000

    init(session: Session, map: MapModel) { (self.session, self.map) = (session, map) }

    func pick(into hike: String? = nil) {
        target = hike
        isPickerShown = true
    }

    func picked(_ result: Result<URL, any Error>) async -> Bool {
        guard case .success(let url) = result else { return false }
        guard let file = Self.read(url) else { problem = String(localized: "Ce fichier n'a pas pu être lu."); return false }
        return await send(file, into: target)
    }

    static func read(_ url: URL) -> File? {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        return (try? Data(contentsOf: url)).map { File(name: url.lastPathComponent, data: $0) }
    }

    /// Vrai quand la randonnée est sur la carte.
    func send(_ file: File, into hike: String? = nil, choice picked: GPXChoice? = nil) async -> Bool {
        guard file.data.count <= Self.maxBytes else { problem = String(localized: "Ce fichier est trop gros (25 Mo au plus)."); return false }
        guard !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            // Une étape s'ajoute à la trace enregistrée : ce qui restait à enregistrer part d'abord.
            if let hike, map.selection?.hikeID == hike, let editor = map.focus?.editor {
                await editor.flush()
                guard editor.isSaved else { throw APIError.network }
            }
            switch try await session.guarded({ try await $0.importGPX(file.data, name: file.name, choice: picked, into: hike, language: Language.current) }) {
            case .needsChoice(let tracks):
                choice = Choice(file: file, tracks: tracks, hike: hike)
                return false
            case .done(let opened):
                choice = nil
                map.present(opened)
                map.notice = hike == nil ? String(localized: "Randonnée importée.") : String(localized: "Étape ajoutée depuis le GPX.")
                return true
            }
        } catch {
            choice = nil
            problem = message(for: error)
            return false
        }
    }
}

struct GPXImportPresenter: ViewModifier {
    @Bindable var importer: GPXImporter
    /// Une randonnée vient d'arriver sur la carte.
    let onImported: () -> Void

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $importer.isPickerShown, allowedContentTypes: [UTType("com.topografix.gpx"), .xml].compactMap(\.self)) { result in
                Task { if await importer.picked(result) { onImported() } }
            }
            .sheet(item: $importer.choice) { choice in
                GPXChoiceSheet(choice: choice, importer: importer, onImported: onImported)
            }
            .alert("Import impossible", isPresented: Binding { importer.problem != nil } set: { if !$0 { importer.problem = nil } }) {
                Button("OK") {}
            } message: {
                Text(importer.problem ?? "")
            }
            .overlay {
                if importer.isWorking, importer.choice == nil {
                    ProgressView("Import en cours…").padding(24).glassEffect(in: .rect(cornerRadius: 24))
                }
            }
    }
}

/// A-62 : plusieurs traces dans le fichier.
private struct GPXChoiceSheet: View {
    let choice: GPXImporter.Choice
    let importer: GPXImporter
    let onImported: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked = GPXChoice.all

    var body: some View {
        NavigationStack {
            Form {
                Picker("Ce fichier contient \(choice.tracks.count) traces.", selection: $picked) {
                    Text("Les fusionner : une trace devient une étape").tag(GPXChoice.all)
                    ForEach(choice.tracks) { track in
                        Text("Seulement « \(name(track)) » (\(Figures.km(track.distance)))").tag(GPXChoice.one(track.index))
                    }
                }
                .pickerStyle(.inline)
            }
            .navigationTitle("Importer un GPX")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fermer", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if importer.isWorking { ProgressView() } else {
                        Button("Importer") { Task { if await importer.send(choice.file, into: choice.hike, choice: picked) { onImported() } } }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func name(_ track: GPXTrack) -> String { track.name.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Trace \(track.index + 1)") }
}
