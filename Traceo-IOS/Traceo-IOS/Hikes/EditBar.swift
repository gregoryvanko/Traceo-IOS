import SwiftUI
import TraceoKit

/// Outils du mode édition, en bas de l'écran : annuler, mode des nouveaux segments, réticule, inverser, boucler ;
/// ou le menu du point ou du segment touché (A-23).
struct EditBar: View {
    let focus: HikeFocus
    let editor: TrackEditor
    let model: MapModel
    @Environment(\.dynamicTypeSize) private var textSize
    /// Point à convertir en bivouac, dont la fiche est à remplir.
    @State private var bivouac: PlaceDraft?

    var body: some View {
        VStack(spacing: 10) {
            switch focus.target {
            case .point(let index) where editor.track.waypoints.indices.contains(index): pointMenu(index)
            case .segment(let index, let coordinate) where editor.track.segments.indices.contains(index): segmentMenu(index, coordinate)
            default: tools
            }
        }
        .padding(12)
        .glassEffect(in: .rect(cornerRadius: 24))
        .sheet(item: $bivouac) { draft in
            PlaceForm(draft: draft, purpose: .creation) { _ in try await model.createBivouac(draft) }
        }
    }

    // MARK: Outils

    @ViewBuilder private var tools: some View {
        let isLarge = textSize.isAccessibilitySize
        (isLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))) {
            if editor.track.waypoints.count < 2 {
                Text(editor.track.waypoints.isEmpty ? "Touchez la carte pour poser le départ." : "Touchez la carte pour continuer la trace.")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                StatsRow(stats: editor.opened.stats, showsRange: false)
            }
            saveState
            Button { focus.isEditing = false } label: { Text("Terminer").bold() }
                .buttonStyle(.glassProminent)
                .fixedSize()
        }
        if focus.showsReticle {
            Button {
                guard let point = model.aim() else { return }
                let mode = model.segmentMode
                focus.edit { $0.adding(point, mode: mode) }
            } label: {
                Label("Ajouter un point sous le réticule", systemImage: "plus.circle.fill").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered)
        }
        HStack(spacing: 4) {
            icon("Annuler", "arrow.uturn.backward", isEnabled: editor.canUndo) { focus.undo() }
                .keyboardShortcut("z", modifiers: .command)
            icon("Rétablir", "arrow.uturn.forward", isEnabled: editor.canRedo) { focus.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            Picker("Nouveaux segments", selection: Bindable(model).segmentMode) {
                Text("Sentiers").tag(Track.Mode.routed)
                Text("Ligne droite").tag(Track.Mode.free)
            }
            .pickerStyle(.segmented)
            icon("Réticule", "scope", isEnabled: true) { focus.showsReticle.toggle() }
                .background(focus.showsReticle ? Color.accentColor.opacity(0.18) : .clear, in: .circle)
                .accessibilityAddTraits(focus.showsReticle ? .isSelected : [])
            Menu {
                Button("Inverser le sens", systemImage: "arrow.left.arrow.right") { focus.edit { $0.reversed() } }
                    .disabled(editor.track.waypoints.count < 2)
                Button("Boucler : revenir au départ", systemImage: "arrow.trianglehead.2.clockwise.rotate.90") {
                    let mode = model.segmentMode
                    focus.edit { $0.looped(mode: mode) }
                }
                .disabled(!editor.track.canLoop)
            } label: {
                Image(systemName: "ellipsis").font(.title3).frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityLabel("Autres actions")
        }
        // Icônes et choix ont une place fixe.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder private var saveState: some View {
        switch editor.saveState {
        case .saved: EmptyView()
        case .pending: ProgressView().controlSize(.small).accessibilityLabel("Enregistrement…")
        case .failed: Image(systemName: "exclamationmark.icloud").foregroundStyle(.red).accessibilityLabel("Non enregistré")
        }
    }

    private func icon(_ label: LocalizedStringKey, _ symbol: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.title3).frame(width: 44, height: 44).contentShape(.rect) }
            .disabled(!isEnabled)
            .accessibilityLabel(label)
    }

    // MARK: Menus

    @ViewBuilder private func pointMenu(_ index: Int) -> some View {
        let point = editor.track.waypoints[index]
        menuHeader("Point \(index + 1) sur \(editor.track.waypoints.count)") {
            Button("Supprimer ce point", systemImage: "trash", role: .destructive) { focus.edit { $0.removing(index) } }
                .labelStyle(.iconOnly)
                .foregroundStyle(.red)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        if !editor.canMove(index) {
            Label("Ce bivouac est partagé : il ne peut pas être déplacé.", systemImage: "lock")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        choices("Ce point") {
            choice("Simple", "circle", isOn: point.stop == nil) { focus.edit { $0.setting(nil, at: index) } }
            choice("Bivouac", "tent", isOn: point.stop == .bivouac) { bivouac = PlaceDraft(PlaceFields(kind: .bivouac), at: point.coordinate) }
            choice("Fin d'étape", "flag", isOn: point.stop == .end) { focus.edit { $0.setting(.end, at: index) } }
        }
        if index > 0 {
            choices("Pour y arriver") { modes(ofSegment: index - 1) }
        }
    }

    @ViewBuilder private func segmentMenu(_ index: Int, _ coordinate: Coordinate) -> some View {
        menuHeader("Segment \(index + 1) sur \(editor.track.segments.count)") { EmptyView() }
        Button { focus.edit { $0.inserting(coordinate, inSegment: index) } } label: {
            Label("Insérer un point ici", systemImage: "plus.circle").frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.bordered)
        choices("Ce segment") { modes(ofSegment: index) }
    }

    @ViewBuilder private func modes(ofSegment index: Int) -> some View {
        let mode = editor.track.segments[index].mode
        choice("Sentiers", "point.bottomleft.forward.to.point.topright.scurvepath", isOn: mode == .routed) { focus.edit { $0.setting(.routed, ofSegment: index) } }
        choice("Ligne droite", "line.diagonal", isOn: mode == .free) { focus.edit { $0.setting(.free, ofSegment: index) } }
        choice("Saut (transport)", "bus", isOn: mode == .jump) { focus.edit { $0.setting(.jump, ofSegment: index) } }
    }

    private func menuHeader(_ title: LocalizedStringKey, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 0) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader).frame(maxWidth: .infinity, alignment: .leading)
            action()
            Button("Fermer", systemImage: "xmark") { focus.target = nil }
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .padding(.leading, 4)
    }

    private func choices(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote).foregroundStyle(.secondary).padding(.leading, 4)
            HStack(alignment: .top, spacing: 8) { content() }
        }
    }

    private func choice(_ label: LocalizedStringKey, _ symbol: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button { if !isOn { action() } } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.body).frame(height: 20)
                Text(label).font(.caption).lineLimit(2).multilineTextAlignment(.center)
            }
            .foregroundStyle(isOn ? .white : .primary)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(isOn ? Color(uiColor: .traceoBlue) : Color.primary.opacity(0.06), in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
