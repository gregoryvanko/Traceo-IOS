import PhotosUI
import SwiftUI
import TraceoKit

struct PhotoStrip: View {
    let focus: PlaceFocus
    let photos: [PlacePhoto]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                    Button { focus.action = .viewer(index) } label: {
                        RemotePhoto(focus: focus, id: photo.id, size: .thumb).frame(width: 104, height: 104).clipShape(.rect(cornerRadius: 12)).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Voir la photo \(index + 1)")
                }
                if focus.isUploading {
                    ProgressView().frame(width: 104, height: 104).background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 12)).accessibilityLabel("Envoi de la photo…")
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}

/// Photo reçue du serveur ; la grande montre sa vignette en attendant.
private struct RemotePhoto: View {
    let focus: PlaceFocus
    let id: String
    let size: PlacePhoto.Size
    @State private var isBroken = false

    var body: some View {
        ZStack {
            if let image = focus.image(id, size) ?? focus.image(id, .thumb) {
                if size == .full {
                    ZoomableImage(image: image)
                } else {
                    Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
                }
            } else if isBroken {
                Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(size == .thumb ? 0.05 : 0))
        .task(id: id) { isBroken = !(await focus.loadImage(id, size)) }
    }
}

/// Photos en plein écran : balayer pour passer de l'une à l'autre, pincer pour agrandir.
private struct PhotoViewer: View {
    let focus: PlaceFocus
    @State var index: Int
    @Environment(\.dismiss) private var dismiss
    @State private var isDeletionAsked = false
    @State private var isWorking = false
    @State private var problem: String?
    @State private var removal: PlaceFocus.Proposal?

    private var photos: [PlacePhoto] { focus.sheet?.photos.photos ?? [] }
    private var photo: PlacePhoto? { photos.indices.contains(index) ? photos[index] : nil }

    var body: some View {
        NavigationStack {
            TabView(selection: $index) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                    RemotePhoto(focus: focus, id: photo.id, size: .full).ignoresSafeArea().tag(index).accessibilityLabel("Photo \(index + 1)")
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .background(.black)
            .navigationTitle(Text(verbatim: "\(index + 1) / \(photos.count)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fermer", systemImage: "xmark") { dismiss() } }
                if let photo, focus.sheet?.isReadOnly == false, !focus.keepsEdits {
                    ToolbarItem(placement: .destructiveAction) {
                        if isWorking { ProgressView() }
                        else if photo.canDelete { Button("Supprimer la photo", systemImage: "trash") { isDeletionAsked = true } }
                        else { Button("Demander le retrait de la photo", systemImage: "flag") { removal = .init(.photo(photo.id)) } }
                    }
                }
            }
            .confirmationDialog("Supprimer cette photo ?", isPresented: $isDeletionAsked, titleVisibility: .visible) {
                Button("Supprimer définitivement", role: .destructive) { if let photo { Task { await delete(photo) } } }
            }
            .alert("Suppression impossible", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
                Button("OK") {}
            } message: {
                Text(problem ?? "")
            }
            // La fiche, derrière, montre la demande envoyée.
            .sheet(item: $removal) { ProposalForm(proposal: $0.content, focus: focus) { dismiss() } }
        }
        .preferredColorScheme(.dark)
    }

    private func delete(_ photo: PlacePhoto) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await focus.deletePhoto(photo.id)
            if photos.isEmpty { dismiss() } else { index = min(index, photos.count - 1) }
        } catch {
            problem = message(for: error)
        }
    }
}

private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomView { ZoomView() }
    func updateUIView(_ view: ZoomView, context: Context) { view.show(image) }

    final class ZoomView: UIScrollView, UIScrollViewDelegate {
        private let picture = UIImageView()

        init() {
            super.init(frame: .zero)
            delegate = self
            maximumZoomScale = 4
            showsVerticalScrollIndicator = false
            showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            picture.contentMode = .scaleAspectFit
            addSubview(picture)
            let tap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom))
            tap.numberOfTapsRequired = 2
            addGestureRecognizer(tap)
        }

        required init?(coder: NSCoder) { fatalError() }

        func show(_ image: UIImage) { if picture.image !== image { picture.image = image } }

        override func layoutSubviews() {
            super.layoutSubviews()
            if zoomScale == 1, picture.frame != bounds { (picture.frame, contentSize) = (CGRect(origin: .zero, size: bounds.size), bounds.size) }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

        @objc private func toggleZoom() { setZoomScale(zoomScale > 1 ? 1 : 2.5, animated: true) }
    }
}

private struct CameraPicker: UIViewControllerRepresentable {
    let onPhoto: (Data?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let owner: CameraPicker
        init(_ owner: CameraPicker) { self.owner = owner }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            owner.onPhoto((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95))
            owner.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { owner.dismiss() }
    }
}

/// Ce qui s'ouvre par-dessus une fiche. Attaché à l'écran, pas à la fiche, qui change de place quand l'appareil tourne.
struct PlaceActions: ViewModifier {
    let focus: PlaceFocus?
    @State private var picked: PhotosPickerItem?

    private enum Item: Identifiable {
        case edit(PlaceDraft), propose(PlaceFocus.Proposal)
        var id: AnyHashable { switch self { case .edit(let draft): ObjectIdentifier(draft); case .propose(let proposal): proposal.id } }
    }

    private var item: Binding<Item?> {
        Binding {
            switch focus?.action {
            case .edit(let draft): .edit(draft)
            case .propose(let proposal): .propose(proposal)
            default: nil
            }
        } set: { if $0 == nil { focus?.action = nil } }
    }

    private var viewed: Int? { if case .viewer(let index) = focus?.action { index } else { nil } }

    private func isShown(_ matches: @escaping (PlaceFocus.Action) -> Bool) -> Binding<Bool> {
        Binding { focus?.action.map(matches) ?? false } set: { if !$0, focus?.action.map(matches) == true { focus?.action = nil } }
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: item) { item in
                if let focus, let former = focus.sheet?.fields {
                    switch item {
                    case .edit(let draft):
                        let canEdit = focus.sheet?.canEdit == true
                        let isKept = focus.keepsEdits
                        PlaceForm(draft: draft, purpose: isKept ? .kept(former) : canEdit ? .edit(former) : .proposal(former)) { comment in
                            if canEdit || isKept { try await focus.save(draft.fields) } else { try await focus.propose(.edit(draft.fields, from: former), comment: comment) }
                        }
                    case .propose(let proposal): ProposalForm(proposal: proposal.content, focus: focus)
                    }
                }
            }
            .confirmationDialog("Supprimer « \(focus?.place.displayName ?? "") » ?", isPresented: isShown { if case .deletion = $0 { true } else { false } }, titleVisibility: .visible) {
                Button("Supprimer définitivement", role: .destructive) { if let focus { Task { await focus.delete() } } }
            } message: {
                if let consequence { Text(consequence) }
            }
            .photosPicker(isPresented: isShown { if case .library = $0 { true } else { false } }, selection: $picked, matching: .images)
            .onChange(of: picked) {
                guard let picked, let focus else { return }
                self.picked = nil
                Task { await focus.addPhoto(try? await picked.loadTransferable(type: Data.self)) }
            }
            .fullScreenCover(isPresented: isShown { if case .camera = $0 { true } else { false } }) {
                CameraPicker { data in if let focus { Task { await focus.addPhoto(data) } } }.ignoresSafeArea()
            }
            .fullScreenCover(isPresented: Binding { viewed != nil } set: { if !$0, viewed != nil { focus?.action = nil } }) {
                if let focus, let viewed { PhotoViewer(focus: focus, index: viewed) }
            }
    }

    /// Les randonnées touchées par la suppression d'un bivouac.
    private var consequence: String? {
        guard let sheet = focus?.sheet else { return nil }
        var parts: [String] = []
        if !sheet.hikes.isEmpty {
            parts.append(String(localized: "Il est utilisé par \(sheet.hikes.map { "« \($0.title) »" }.formatted(.list(type: .and))) : son point y deviendra une fin d'étape sans bivouac."))
        }
        if sheet.otherHikeCount > 0 { parts.append(String(localized: "Il est aussi utilisé par \(sheet.otherHikeCount) randonnées d'autres personnes.")) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
