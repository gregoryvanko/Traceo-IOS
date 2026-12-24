import CoreGraphics
import Foundation

/// Style du fond « Randonnée », repris du web (`public/js/vector-style.js`) : sentiers bien visibles, le
/// reste en tons clairs. Tuiles au schéma OpenMapTiles.
enum HikingStyle {
    static let background: UInt32 = 0xF4F2EC

    typealias Filter = @Sendable (VectorTile.Layer, VectorTile.Feature) -> Bool

    enum Paint: Sendable {
        case fill(UInt32)
        case line(UInt32, width: @Sendable (Double) -> Double, dash: [CGFloat])
    }

    struct PaintRule: Sendable {
        let layer: String
        let minZoom: Int
        let paint: Paint
        let filter: Filter
    }

    /// Largeur qui croît avec le zoom entre des paliers (interpolation exponentielle de base 1,6).
    static func size(_ stops: [(Double, Double)]) -> @Sendable (Double) -> Double {
        { zoom in
            guard zoom > stops[0].0 else { return stops[0].1 }
            for (a, b) in zip(stops, stops.dropFirst()) where zoom < b.0 {
                let t = (pow(1.6, zoom - a.0) - 1) / (pow(1.6, b.0 - a.0) - 1)
                return a.1 + t * (b.1 - a.1)
            }
            return stops[stops.count - 1].1
        }
    }

    // MARK: Surfaces et lignes, dans l'ordre du dessin

    static let paintRules: [PaintRule] = {
        func fill(_ layer: String, _ color: UInt32, _ classes: Set<String>? = nil, from minZoom: Int = 0) -> PaintRule {
            PaintRule(layer: layer, minZoom: minZoom, paint: .fill(color)) { layer, feature in
                feature.type == .polygon && (classes?.contains(layer.string("class", of: feature) ?? "") ?? true)
            }
        }
        func line(
            _ layer: String, _ color: UInt32, _ width: @escaping @Sendable (Double) -> Double,
            dash: [CGFloat] = [], _ classes: Set<String>? = nil, from minZoom: Int = 0
        ) -> PaintRule {
            PaintRule(layer: layer, minZoom: minZoom, paint: .line(color, width: width, dash: dash)) { layer, feature in
                guard feature.type == .line else { return false }
                let kind = layer.string("class", of: feature) ?? ""
                if let classes, !classes.contains(kind) { return false }
                // Un quai n'est pas un sentier ; un tunnel routier ou ferroviaire tromperait un marcheur.
                if layer.string("subclass", of: feature) == "platform" { return false }
                return layer.string("brunnel", of: feature) != "tunnel" || kind == "path" || kind == "track"
            }
        }
        // Route : un trait gris plus large dessous fait le bord.
        func road(_ classes: Set<String>, _ color: UInt32, from minZoom: Int, _ stops: [(Double, Double)]) -> [PaintRule] {
            let width = size(stops)
            return [
                line("transportation", 0xB9B3A8, { width($0) + 1.4 }, classes, from: minZoom),
                line("transportation", color, width, classes, from: minZoom),
            ]
        }
        let border = PaintRule(layer: "boundary", minZoom: 0, paint: .line(0x9A8FA8, width: { _ in 1.2 }, dash: [6, 3])) { layer, feature in
            feature.type == .line && layer.number("admin_level", of: feature) == 2 && layer.number("maritime", of: feature) != 1
        }
        return [
            fill("landuse", 0xEBE7DF, ["residential", "suburb", "neighbourhood", "commercial", "industrial", "retail"]),
            fill("landcover", 0xE6EFD3, ["grass", "farmland"]),
            fill("landcover", 0xC5DFB3, ["wood"]),
            fill("landcover", 0xD5E6DF, ["wetland"]),
            fill("landcover", 0xE4E0D8, ["rock", "sand"]),
            fill("landcover", 0xFFFFFF, ["ice"]),
            fill("water", 0xA9D3EE),
            line("waterway", 0x79B7E0, size([(10, 0.5), (14, 1.2), (18, 5)])),
            fill("building", 0xD9D3C8, from: 14),
            border,
        ]
            + road(["minor", "service"], 0xFFFFFF, from: 13, [(13, 0.6), (15, 2.5), (18, 11)])
            + road(["tertiary", "secondary"], 0xFFFFFF, from: 11, [(11, 0.8), (15, 4), (18, 14)])
            + road(["primary", "trunk"], 0xFBE6A2, from: 8, [(8, 0.6), (12, 2), (15, 5), (18, 16)])
            + road(["motorway"], 0xF3C178, from: 7, [(7, 0.8), (12, 2.6), (15, 6), (18, 18)])
            + [
                line("transportation", 0x8D8D8D, size([(10, 0.5), (15, 1.4), (18, 3)]), ["rail"], from: 10),
                line("transportation", 0xA0622D, size([(12, 0.6), (15, 1.6), (18, 3.5)]), ["track"], from: 12),
                line("transportation", 0x8A4B1F, { _ in 1.4 }, dash: [4, 2], ["path"], from: 13),
            ]
    }()

    // MARK: Noms, du plus au moins prioritaire

    struct Font: Hashable, Sendable {
        enum Weight: Sendable { case medium, semibold }
        let size: CGFloat
        var weight = Weight.semibold
        var italic = false
    }

    enum Mark: Sendable {
        case peak, hut

        var outline: [CGPoint] {
            switch self {
            case .peak: [(0, -5), (5, 4), (-5, 4)].map(CGPoint.init)
            case .hut: [(0, -5), (5, -1), (4, -1), (4, 4), (-4, 4), (-4, -1), (-5, -1)].map(CGPoint.init)
            }
        }
    }

    struct LabelRule: Sendable {
        let layer: String
        let zooms: ClosedRange<Int>
        let font: Font
        let color: UInt32
        var mark: Mark?
        var alongLine = false
        let filter: Filter
    }

    static let labelRules: [LabelRule] = {
        @Sendable func isPoint(_ key: String, _ values: Set<String>) -> Filter {
            { layer, feature in feature.type == .point && values.contains(layer.string(key, of: feature) ?? "") }
        }
        func place(_ classes: Set<String>, _ font: Font, _ zooms: ClosedRange<Int>) -> LabelRule {
            LabelRule(layer: "place", zooms: zooms, font: font, color: 0x222222, filter: isPoint("class", classes))
        }
        func peaks(_ zooms: ClosedRange<Int>, rank: Double) -> LabelRule {
            LabelRule(layer: "mountain_peak", zooms: zooms, font: Font(size: 11), color: 0x5B3A1E, mark: .peak) { layer, feature in
                isPoint("class", ["peak", "volcano"])(layer, feature) && (layer.number("rank", of: feature) ?? .infinity) <= rank
            }
        }
        return [
            place(["country"], Font(size: 14), 3...7),
            place(["city"], Font(size: 13), 5...6),
            place(["city", "town"], Font(size: 15), 7...16),
            place(["village"], Font(size: 13), 11...17),
            // Les sommets principaux seulement tant que la carte montre une grande région.
            peaks(11...12, rank: 1),
            peaks(13...20, rank: 6),
            LabelRule(layer: "poi", zooms: 14...20, font: Font(size: 11), color: 0x1D4ED8, mark: .hut, filter: isPoint("subclass", ["alpine_hut", "wilderness_hut"])),
            place(["hamlet", "suburb", "neighbourhood", "isolated_dwelling"], Font(size: 11, weight: .medium), 14...20),
            LabelRule(layer: "water_name", zooms: 13...20, font: Font(size: 11, weight: .medium, italic: true), color: 0x2B6F9E) { _, feature in feature.type == .point },
            LabelRule(layer: "transportation_name", zooms: 15...20, font: Font(size: 11, weight: .medium), color: 0x444444, alongLine: true) { _, feature in feature.type == .line },
        ]
    }()

    /// Nom dans la langue de l'interface (« Louvain » en français), sinon le nom local.
    static func name(_ layer: VectorTile.Layer, _ feature: VectorTile.Feature, language: String) -> String? {
        ["name:\(language)", "name:latin", "name"].lazy
            .compactMap { layer.string($0, of: feature) }
            .first { !$0.isEmpty }
    }

    /// « Mont Blanc 4808 m », sans coupure avant « m » ; le nom seul si l'altitude est inconnue.
    static func peakLabel(name: String, elevation: Double?) -> String {
        guard let elevation, elevation.isFinite else { return name }
        return "\(name) \(Int(elevation.rounded()))\u{00A0}m"
    }
}
