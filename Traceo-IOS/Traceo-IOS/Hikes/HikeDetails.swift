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
        }
        .font(.subheadline.weight(.medium).monospacedDigit())
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hasRange: Bool { showsRange && stats.minElevation != nil }

    @ViewBuilder private var main: some View {
        let hasElevation = stats.minElevation != nil
        figure("arrow.left.and.right", Figures.km(Double(stats.distance)), "Distance")
        Spacer(minLength: 8)
        figure("arrow.up", hasElevation ? Figures.meters(Double(stats.ascent)) : "–", "Dénivelé positif")
        Spacer(minLength: 8)
        figure("arrow.down", hasElevation ? Figures.meters(Double(stats.descent)) : "–", "Dénivelé négatif")
    }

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

/// Auteur et date de publication (randonnée publique), puis description.
struct HikeIntroduction: View {
    let hike: Hike

    var body: some View {
        if hike.isPublic || !hike.description.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if hike.isPublic, let date = hike.publishedAt.map(Figures.date) {
                    Text(hike.author.map { String(localized: "Publiée par \($0) le \(date).") } ?? String(localized: "Utilisateur supprimé · publiée le \(date)."))
                        .foregroundStyle(.secondary)
                }
                if !hike.description.isEmpty { Text(hike.description).textSelection(.enabled) }
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct StageList: View {
    let focus: HikeFocus
    /// Après le choix d'une étape.
    var onChoose: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Étapes").font(.headline).accessibilityAddTraits(.isHeader)
            if focus.opened.stages.isEmpty {
                Text("Cette randonnée n'a pas encore de trace.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(focus.opened.stages) { stage in
                StageRow(stage: stage, isChosen: focus.stage == stage) {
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
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .foregroundStyle(stage.stop == .bivouac ? Color(uiColor: .traceoBlue) : .primary)
                    .frame(width: 24, height: 22)
                    .accessibilityLabel(end)
                VStack(alignment: .leading, spacing: 4) {
                    Text(stage.displayName).font(.body.weight(.semibold))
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
