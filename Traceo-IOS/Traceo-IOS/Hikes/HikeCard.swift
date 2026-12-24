import SwiftUI
import TraceoKit

/// Randonnée ouverte sur la carte : carte à trois hauteurs en bas de l'iPhone, panneau latéral ailleurs.
struct HikeCard: View {
    enum Level: Int, CaseIterable { case figures, profile, stages }

    let hike: SelectedHike
    let model: MapModel
    let importer: GPXImporter
    /// `nil` : panneau latéral, qui montre tout.
    var level: Binding<Level>?
    /// Hauteur au plus, quand tout est montré.
    var maxHeight: Double?
    @State private var sheet: Sheet?
    @State private var isDeletionAsked = false
    @State private var problem: String?
    @State private var published: Publishing?
    @State private var unpublished: Publishing?
    @State private var isStarting = false
    @State private var isErasureAsked = false
    @Environment(Session.self) private var session

    private enum Sheet: Identifiable {
        case export, details, stage(Stage)
        var id: String {
            switch self {
            case .export: "export"
            case .details: "details"
            case .stage(let stage): "stage\(stage.index)"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let level { handle(level) }
            header
            if let level {
                switch level.wrappedValue {
                case .figures: figures.padding(.bottom, 14)
                case .profile:
                    figures
                    chart
                    if let focus = hike.focus, let stage = focus.stage {
                        StageRow(stage: stage, isChosen: true, actions: actions(focus)) { choose(stage) }.padding(12)
                    }
                case .stages: details
                }
            } else {
                details
            }
        }
        .frame(maxHeight: heightLimit)
        .clipShape(.rect(cornerRadius: 24))
        .glassEffect(in: .rect(cornerRadius: 24))
        .sheet(item: $sheet) { sheet in
            if let focus = hike.focus {
                switch sheet {
                case .export: GPXExportSheet(id: hike.id, title: hike.title, stages: focus.opened.stages)
                case .details: HikeDetailsSheet(model: model, hike: focus.opened.hike)
                case .stage(let stage): StageSheet(stage: stage, focus: focus, model: model)
                }
            }
        }
        .modifier(PublishingActions(published: $published, unpublished: $unpublished, model: model))
        .confirmationDialog("Supprimer la randonnée « \(hike.title) » ?", isPresented: $isDeletionAsked, titleVisibility: .visible) {
            Button("Supprimer définitivement", role: .destructive) {
                Task { do { try await model.delete(hike.id) } catch { problem = message(for: error) } }
            }
        } message: {
            Text("Ses bivouacs sont conservés.")
        }
        .confirmationDialog("Fermer « \(hike.title) » ?", isPresented: $isErasureAsked, titleVisibility: .visible) {
            Button("Fermer et effacer", role: .destructive) { Task { await model.stopFollowing() } }
        } message: {
            Text("Elle n'est plus publique ou a été supprimée : elle sera effacée de l'appareil, sans retour possible.")
        }
        .alert("Suppression impossible", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    private var heightLimit: CGFloat? {
        guard let level else { return .infinity }
        return level.wrappedValue == .stages ? maxHeight.map { CGFloat($0) } : nil
    }

    // MARK: En-tête

    private func handle(_ level: Binding<Level>) -> some View {
        Button {
            withAnimation(.snappy) { level.wrappedValue = Level(rawValue: level.wrappedValue.rawValue + 1) ?? .figures }
        } label: {
            Capsule().fill(.secondary).frame(width: 36, height: 5).frame(maxWidth: .infinity).frame(height: 24).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(level.wrappedValue == .stages ? "Réduire la fiche" : "Agrandir la fiche")
        .highPriorityGesture(resize(level))
    }

    private func resize(_ level: Binding<Level>) -> some Gesture {
        DragGesture(minimumDistance: 10).onEnded { drag in
            let travel = drag.predictedEndTranslation.height
            let steps = travel < -260 ? 2 : travel < -20 ? 1 : travel > 260 ? -2 : travel > 20 ? -1 : 0
            let wanted = min(max(level.wrappedValue.rawValue + steps, 0), Level.allCases.count - 1)
            withAnimation(.snappy) { level.wrappedValue = Level(rawValue: wanted) ?? .figures }
        }
    }

    @ViewBuilder private var header: some View {
        let content = HStack(spacing: 0) {
            Text(hike.title)
                .font(.headline)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let focus = hike.focus {
                if focus.opened.hike.isPublic, !hike.isMine, !isFollowing {
                    FavoriteButton(item: .hike(hike.id), isOn: Bindable(focus).isFavorite).frame(width: 44, height: 44).contentShape(.rect)
                }
                if focus.editor != nil, !focus.isEditing {
                    Button("Modifier la trace", systemImage: "pencil") { withAnimation(.snappy) { focus.isEditing = true } }
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                if !isFollowing, !focus.isEditing, !focus.opened.profile.points.isEmpty { followButton }
                menu(focus)
            }
            Button(isFollowing ? "Quitter le suivi" : "Fermer", systemImage: "xmark") { close() }
                .keyboardShortcut(.cancelAction)
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        if let level { content.contentShape(.rect).gesture(resize(level)) } else { content.padding(.top, 8) }
    }

    private var isFollowing: Bool { model.following != nil }

    /// C-20.
    private var followButton: some View {
        Button {
            isStarting = true
            Task {
                await model.follow()
                isStarting = false
            }
        } label: {
            Group { if isStarting { ProgressView() } else { Image(systemName: "figure.hiking") } }.frame(width: 44, height: 44).contentShape(.rect)
        }
        .disabled(isStarting)
        .accessibilityLabel("Suivre cette randonnée")
    }

    private func close() {
        if !isFollowing { model.deselect() } else if model.isFollowedGone { isErasureAsked = true } else { Task { await model.stopFollowing() } }
    }

    private var exportButton: some View {
        Button("Exporter en GPX", systemImage: "arrow.down.document") {
            Task {
                await hike.focus?.editor?.flush() // le fichier vient du serveur
                sheet = .export
            }
        }
    }

    private func menu(_ focus: HikeFocus) -> some View {
        Menu {
            let opened = focus.opened.hike
            if opened.isPublic, !isFollowing {
                ShareLink("Partager", item: session.server.link(to: .hike(hike.id)), subject: Text(hike.title), preview: SharePreview(hike.title))
            }
            if !focus.opened.stages.isEmpty {
                exportButton
                if !isFollowing, opened.isPublic || hike.isMine {
                    Button(model.offline.entry(hike.id)?.pack.status == .ready ? "Disponible hors ligne" : "Rendre disponible hors ligne", systemImage: "arrow.down.circle") {
                        Task {
                            await focus.editor?.flush() // la copie vient du serveur
                            model.offlineRequest = OfflineRequest(id: hike.id, title: hike.title)
                        }
                    }
                }
            }
            if focus.editor != nil {
                Divider()
                Button("Titre et description", systemImage: "character.cursor.ibeam") { sheet = .details }
                Button("Ajouter une étape depuis un GPX", systemImage: "square.and.arrow.down") { importer.pick(into: hike.id) }
                let publishing = Publishing(id: hike.id, title: hike.title, description: opened.description, isMine: hike.isMine)
                if opened.isPublic {
                    Button("Rendre privée", systemImage: "lock") { unpublished = publishing }
                } else if hike.isMine {
                    Button("Publier", systemImage: "globe") { published = publishing }
                }
                Divider()
                Button("Supprimer la randonnée", systemImage: "trash", role: .destructive) { isDeletionAsked = true }
            }
        } label: {
            Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel("Autres actions")
    }

    /// Ce que l'on peut faire d'une étape ; rien en lecture.
    private func actions(_ focus: HikeFocus) -> StageActions? {
        guard focus.editor != nil else { return nil }
        return StageActions(count: focus.opened.stages.count) { sheet = .stage($0) } remove: { focus.remove($0) }
    }

    // MARK: Contenu

    @ViewBuilder private var figures: some View {
        Group {
            if let focus = hike.focus {
                StatsRow(stats: focus.opened.stats)
            } else if hike.isFailing {
                HStack {
                    Text("Randonnée impossible à charger.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Réessayer") { model.reopen() }.bold()
                }
                .font(.subheadline)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .frame(minHeight: 24)
        .padding(.horizontal, 16)
    }

    @ViewBuilder private var chart: some View {
        if let focus = hike.focus, !focus.opened.stages.isEmpty {
            ProfileChart(focus: focus, place: model.following?.place, isStale: model.following?.isStale ?? false).frame(height: 130).padding(.horizontal, 12).padding(.vertical, 12)
        }
    }

    private var details: some View {
        ScrollViewReader { scroll in ScrollView {
            VStack(spacing: 0) {
                figures
                chart
                if let focus = hike.focus {
                    VStack(spacing: 16) {
                        HikeIntroduction(hike: focus.opened.hike, reviews: isFollowing ? .none : focus.reviews.summary) { withAnimation { scroll.scrollTo("reviews", anchor: .top) } }
                        StageList(focus: focus, actions: actions(focus)) { shown() }
                        if focus.opened.hike.isPublic, !isFollowing { ReviewSection(model: focus.reviews).id("reviews") }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .padding(.top, 4)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize) }
    }

    private func choose(_ stage: Stage) {
        hike.focus?.toggle(stage)
        shown()
    }

    /// La carte montre l'étape choisie ; sur iPhone, la fiche s'abaisse pour la laisser voir.
    private func shown() {
        if hike.focus?.stage != nil, let level { withAnimation(.snappy) { level.wrappedValue = .profile } }
        model.frameFocus()
    }
}
