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
        .confirmationDialog("Supprimer la randonnée « \(hike.title) » ?", isPresented: $isDeletionAsked, titleVisibility: .visible) {
            Button("Supprimer définitivement", role: .destructive) {
                Task { do { try await model.delete(hike.id) } catch { problem = message(for: error) } }
            }
        } message: {
            Text("Ses bivouacs sont conservés.")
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
                if focus.editor == nil {
                    if !focus.opened.stages.isEmpty { exportButton.labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(.rect) }
                } else {
                    if !focus.isEditing {
                        Button("Modifier la trace", systemImage: "pencil") { withAnimation(.snappy) { focus.isEditing = true } }
                            .labelStyle(.iconOnly)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    menu(focus)
                }
            }
            Button("Fermer", systemImage: "xmark") { model.deselect() }
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        if let level { content.contentShape(.rect).gesture(resize(level)) } else { content.padding(.top, 8) }
    }

    private var exportButton: some View {
        Button("Exporter en GPX", systemImage: "square.and.arrow.up") {
            Task {
                await hike.focus?.editor?.flush() // le fichier vient du serveur
                sheet = .export
            }
        }
    }

    private func menu(_ focus: HikeFocus) -> some View {
        Menu {
            Button("Titre et description", systemImage: "character.cursor.ibeam") { sheet = .details }
            Button("Ajouter une étape depuis un GPX", systemImage: "square.and.arrow.down") { importer.pick(into: hike.id) }
            if !focus.opened.stages.isEmpty { exportButton }
            Divider()
            Button("Supprimer la randonnée", systemImage: "trash", role: .destructive) { isDeletionAsked = true }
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
            ProfileChart(focus: focus).frame(height: 130).padding(.horizontal, 12).padding(.vertical, 12)
        }
    }

    private var details: some View {
        ScrollView {
            VStack(spacing: 0) {
                figures
                chart
                if let focus = hike.focus {
                    VStack(spacing: 16) {
                        HikeIntroduction(hike: focus.opened.hike)
                        StageList(focus: focus, actions: actions(focus)) { shown() }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .padding(.top, 4)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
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
