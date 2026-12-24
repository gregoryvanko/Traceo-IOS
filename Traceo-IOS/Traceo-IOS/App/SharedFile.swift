import SwiftUI
import TraceoKit
import UIKit

/// Fichier reçu du serveur, prêt pour la feuille de partage d'iOS.
struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }

    /// Un seul export gardé à la fois ; iOS vide ce dossier de lui-même.
    init(_ file: DownloadedFile) throws {
        let folder = URL.temporaryDirectory.appending(path: "export", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appending(path: file.name)
        try file.data.write(to: url, options: .completeFileProtection)
    }
}

extension View {
    func sharing(_ file: Binding<SharedFile?>) -> some View {
        sheet(item: file) { shared in
            ShareSheet(url: shared.url) { file.wrappedValue = nil }.presentationDetents([.medium, .large])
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
