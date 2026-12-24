import Charts
import SwiftUI
import TraceoKit

/// Profil altimétrique : le toucher montre l'endroit sur la trace.
struct ProfileChart: View {
    let focus: HikeFocus
    /// Où je suis, en suivi.
    var place: TrackFollower.Place?
    var isStale = false

    var body: some View {
        if focus.opened.profile.hasElevation {
            ProfileCurve(opened: focus.opened, stage: focus.stage)
                .chartOverlay { chart in
                    PlaceLayer(place: place, isStale: isStale, chart: chart)
                    CursorLayer(focus: focus, chart: chart)
                }
        } else {
            Text("Pas d'altitude : la trace ne contient que des lignes droites.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// La courbe, à part : elle n'est pas redessinée quand le doigt glisse.
private struct ProfileCurve: View {
    let opened: OpenedHike
    let stage: Stage?

    private struct Sample: Identifiable {
        let id: Int
        let km: Double
        let elevation: Double
    }

    var body: some View {
        let points = opened.profile.points
        let samples = opened.profile.sampled().compactMap { index in
            points[index].elevation.map { Sample(id: index, km: points[index].distance / 1000, elevation: $0) }
        }
        let elevations = elevationDomain
        Chart {
            if let stage {
                RectangleMark(xStart: .value("Début", points[stage.range.lowerBound].distance / 1000), xEnd: .value("Fin", points[stage.range.upperBound].distance / 1000))
                    .foregroundStyle(Color.accentColor.opacity(0.18))
                    .accessibilityHidden(true)
            }
            ForEach(samples) { sample in
                AreaMark(x: .value("Distance", sample.km), yStart: .value("Bas", elevations.lowerBound), yEnd: .value("Altitude", sample.elevation))
                    .foregroundStyle(Color.accentColor.opacity(0.15))
                    .accessibilityHidden(true)
                LineMark(x: .value("Distance", sample.km), y: .value("Altitude", sample.elevation))
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
            }
            ForEach(opened.stages.dropLast()) { stage in
                RuleMark(x: .value("Fin d'étape", points[stage.range.upperBound].distance / 1000))
                    .foregroundStyle(Color.primary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .accessibilityHidden(true)
            }
        }
        .chartXScale(domain: 0...max((points.last?.distance ?? 0) / 1000, 0.001))
        .chartYScale(domain: elevations)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisTick()
                AxisValueLabel(collisionResolution: .greedy) { if let km = value.as(Double.self) { Text(Figures.km(km * 1000)) } }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel { if let meters = value.as(Double.self) { Text(Figures.meters(meters)) } }
            }
        }
        .accessibilityLabel("Profil altimétrique")
    }

    /// Un peu d'air autour de la courbe ; un terrain plat ne prend pas des airs de montagne.
    private var elevationDomain: ClosedRange<Double> {
        let low = Double(opened.stats.minElevation ?? 0), high = Double(opened.stats.maxElevation ?? 0)
        let margin = max((high - low) * 0.08, (50 - (high - low)) / 2, 2)
        return (low - margin)...(high + margin)
    }
}

/// Ma place sur le profil (C-13).
private struct PlaceLayer: View {
    let place: TrackFollower.Place?
    let isStale: Bool
    let chart: ChartProxy

    var body: some View {
        GeometryReader { geometry in
            if let passage = place?.passage, let elevation = passage.elevation, let plot = chart.plotFrame.map({ geometry[$0] }),
               let x = chart.position(forX: passage.distance / 1000), let y = chart.position(forY: elevation) {
                let color = isStale ? Color.gray : place?.isFar == true ? .red : .blue
                Rectangle().fill(color).frame(width: 1.5, height: plot.height).position(x: plot.minX + x, y: plot.midY)
                Circle().fill(color).stroke(.white, lineWidth: 2.5).frame(width: 15, height: 15).position(x: plot.minX + x, y: plot.minY + y)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Repère et valeurs de l'endroit touché.
private struct CursorLayer: View {
    let focus: HikeFocus
    let chart: ChartProxy

    var body: some View {
        GeometryReader { geometry in
            let plot = chart.plotFrame.map { geometry[$0] } ?? .zero
            ZStack(alignment: .topLeading) {
                Color.clear
                if let point = focus.cursorPoint, let elevation = point.elevation,
                   let x = chart.position(forX: point.distance / 1000), let y = chart.position(forY: elevation) {
                    Rectangle().fill(.primary).frame(width: 1, height: plot.height).offset(x: plot.minX + x, y: plot.minY)
                    Circle().fill(Color.accentColor).stroke(.white, lineWidth: 2).frame(width: 12, height: 12)
                        .offset(x: plot.minX + x - 6, y: plot.minY + y - 6)
                    Text(verbatim: "\(Figures.km(point.distance)) · \(Figures.meters(elevation))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black, in: .capsule)
                        .fixedSize()
                        // Du côté où il y a la place, pour ne jamais sortir du graphique.
                        .frame(maxWidth: .infinity, alignment: x < plot.width / 2 ? .trailing : .leading)
                        .padding(.leading, plot.minX)
                }
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { touch in
                let x = min(max(touch.location.x - plot.minX, 0), plot.width)
                guard let km = chart.value(atX: x, as: Double.self) else { return }
                focus.cursor = focus.opened.profile.index(atDistance: km * 1000)
            })
        }
        .accessibilityHidden(true)
    }
}
