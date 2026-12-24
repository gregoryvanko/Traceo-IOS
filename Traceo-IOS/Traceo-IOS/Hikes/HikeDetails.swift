import SwiftUI
import TraceoKit

/// Distance, D+, D- et altitudes.
struct StatsRow: View {
    let stats: TrackStats
    /// Une étape se contente de sa distance et de ses dénivelés, comme sur le web.
    var showsRange = true

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                main
                if hasRange { Spacer(minLength: 8); range }
            }
            // Panneau étroit ou grands caractères : les altitudes passent à la ligne.
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 0) { main }
                if hasRange { range }
            }
            // Très grands caractères : un chiffre par ligne.
            VStack(alignment: .leading, spacing: 4) {
                distance
                ascent
                descent
                if hasRange { range }
            }
        }
        .font(.subheadline.weight(.medium).monospacedDigit())
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hasRange: Bool { showsRange && stats.minElevation != nil }

    @ViewBuilder private var main: some View {
        distance
        Spacer(minLength: 8)
        ascent
        Spacer(minLength: 8)
        descent
    }

    private var distance: some View { figure("arrow.left.and.right", Figures.km(Double(stats.distance)), "Distance") }
    private var ascent: some View { figure("arrow.up", climb(Double(stats.ascent)), "Dénivelé positif") }
    private var descent: some View { figure("arrow.down", climb(Double(stats.descent)), "Dénivelé négatif") }
    private func climb(_ meters: Double) -> String { stats.minElevation != nil ? Figures.meters(meters) : "–" }

    @ViewBuilder private var range: some View {
        if let low = stats.minElevation, let high = stats.maxElevation {
            figure("mountain.2", "\(low.formatted()) – \(Figures.meters(Double(high)))", "Altitudes minimale et maximale")
        }
    }

    private func figure(_ symbol: String, _ value: String, _ label: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).imageScale(.small).foregroundStyle(.secondary)
            Text(value)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

/// Auteur, date de publication et note (randonnée publique), puis description.
struct HikeIntroduction: View {
    let hike: Hike
    let reviews: ReviewSummary
    /// Toucher la note montre les avis.
    var showReviews: () -> Void = {}

    var body: some View {
        if hike.isPublic || hike.isMine || !hike.description.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if hike.isPublic, let date = hike.publishedAt.map(Figures.date) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        LoginLine(text: hike.author.map { String(localized: "Publiée par \($0) le \(date).") } ?? String(localized: "Utilisateur supprimé · publiée le \(date)."), login: hike.author)
                        Spacer(minLength: 0)
                        if reviews.count > 0 { Button(action: showReviews) { RatingBadge(summary: reviews) }.buttonStyle(.plain).accessibilityHint("Voir les avis") }
                    }
                    .foregroundStyle(.secondary)
                    // La description, sélectionnable, déborde pour le toucher sur la ligne du dessus.
                    .zIndex(1)
                } else if hike.isMine {
                    Label("Privée : vous seul la voyez.", systemImage: "lock").foregroundStyle(.secondary)
                }
                if !hike.description.isEmpty { Text(hike.description).textSelection(.enabled) }
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Modifier ou supprimer une étape (A-43, A-47).
struct StageActions {
    let count: Int
    let edit: (Stage) -> Void
    let remove: (Stage) -> Void
}

struct StageList: View {
    let focus: HikeFocus
    var actions: StageActions?
    /// Après le choix d'une étape.
    var onChoose: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Étapes").font(.headline).accessibilityAddTraits(.isHeader)
            if focus.opened.stages.isEmpty {
                Text("Cette randonnée n'a pas encore de trace.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(focus.opened.stages) { stage in
                StageRow(stage: stage, isChosen: focus.stage == stage, actions: actions) {
                    focus.toggle(stage)
                    onChoose()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StageRow: View {
    let stage: Stage
    let isChosen: Bool
    var actions: StageActions?
    let toggle: () -> Void
    @State private var isRemovalAsked = false

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .foregroundStyle(stage.stop == .bivouac ? Color.accentColor : .primary)
                    .frame(width: 24, height: 22)
                    .accessibilityLabel(end)
                VStack(alignment: .leading, spacing: 4) {
                    Text(stage.displayName).font(.body.weight(.semibold))
                        // Place du menu, posé par-dessus.
                        .padding(.trailing, actions == nil ? 0 : 32)
                    if let bivouac = stage.bivouac { Text(bivouac.displayName).font(.subheadline).foregroundStyle(.secondary) }
                    StatsRow(stats: stage.stats, showsRange: false)
                    if !stage.note.isEmpty { Text(stage.note).font(.subheadline).foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isChosen ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05), in: .rect(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityHint("Mettre l'étape en évidence")
        .overlay(alignment: .topTrailing) {
            if let actions {
                Menu {
                    Button("Modifier l'étape", systemImage: "pencil") { actions.edit(stage) }
                    // Une seule étape : rien à supprimer (A-47).
                    if actions.count > 1 { Button("Supprimer l'étape", systemImage: "trash", role: .destructive) { isRemovalAsked = true } }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect)
                }
                .accessibilityLabel("Actions sur l'étape \(stage.index + 1)")
            }
        }
        .confirmationDialog("Supprimer l'étape « \(stage.displayName) » ?", isPresented: $isRemovalAsked, titleVisibility: .visible) {
            Button("Supprimer l'étape", role: .destructive) { actions?.remove(stage) }
        } message: {
            Text(consequence)
        }
    }

    private var consequence: LocalizedStringKey {
        if stage.index == 0 { return "Ses points sont retirés ; la randonnée part de la fin de cette étape. En mode édition, « Annuler » la rétablit." }
        if stage.index + 1 == actions?.count { return "Ses points sont retirés ; la randonnée s'arrête à la fin de l'étape précédente. En mode édition, « Annuler » la rétablit." }
        return "Ses points sont retirés ; un saut (en pointillé, hors distance et D+) relie l'étape précédente à la suivante. En mode édition, « Annuler » la rétablit."
    }

    private var symbol: String {
        switch stage.stop {
        case .bivouac: "tent"
        case .end: "flag"
        case nil: "flag.checkered"
        }
    }
    private var end: LocalizedStringKey {
        switch stage.stop {
        case .bivouac: "Fin au bivouac"
        case .end: "Fin d'étape sans bivouac"
        case nil: "Arrivée"
        }
    }
}
