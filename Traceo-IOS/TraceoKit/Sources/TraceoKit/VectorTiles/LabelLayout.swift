import CoreGraphics
import CoreText
import Foundation

/// Un nom à écrire sur la carte. Positions en points de la carte entière au zoom dessiné, pour que deux
/// tuiles voisines placent le même nom exactement au même endroit.
struct Label {
    let lines: [TextLine]
    let mark: HikingStyle.Mark?
    let color: UInt32
    let anchor: CGPoint
    /// Inclinaison, pour un nom écrit le long d'une route.
    let angle: CGFloat
    let box: CGRect
    fileprivate let priority: Priority

    fileprivate struct Priority: Comparable {
        let rule: Int
        let rank, height: Double
        let x, y: CGFloat
        let text: String

        static func < (a: Priority, b: Priority) -> Bool {
            (a.rule, a.rank, a.height, a.x, a.y, a.text) < (b.rule, b.rank, b.height, b.x, b.y, b.text)
        }
    }
}

enum LabelLayout {
    /// Largeur regardée autour d'une tuile : un nom peut déborder de la tuile voisine, ou en gêner un autre.
    static let margin = TileRenderer.tileSize
    private static let markRadius: CGFloat = 5
    private static let lineRepeat: CGFloat = 320

    /// Noms à écrire dans `area`. Le calcul part de `area` élargie de `margin` et donne le même résultat pour
    /// deux tuiles voisines : un nom coupé par leur bord est écrit moitié par l'une, moitié par l'autre.
    static func labels(in area: CGRect, zoom: Int, tiles: [TileID: VectorTile], language: String) -> [Label] {
        let wide = area.insetBy(dx: -margin, dy: -margin)
        var candidates: [Label] = []
        for (id, tile) in tiles {
            let side = TileRenderer.tileSize * pow(2, CGFloat(zoom - id.z))
            let origin = CGPoint(x: CGFloat(id.x) * side, y: CGFloat(id.y) * side)
            for (index, rule) in HikingStyle.labelRules.enumerated() where rule.zooms.contains(zoom) {
                guard let layer = tile.layers[rule.layer] else { continue }
                let scale = side / layer.extent
                let whole = CGRect(x: 0, y: 0, width: layer.extent, height: layer.extent)
                for feature in layer.features where rule.filter(layer, feature) {
                    // Les tuiles se recouvrent un peu : un point n'est lu que dans la sienne.
                    func isOwn(_ p: CGPoint) -> Bool { p.x >= 0 && p.y >= 0 && p.x < whole.maxX && p.y < whole.maxY }
                    func world(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale) }
                    if rule.alongLine {
                        guard let name = HikingStyle.name(layer, feature, language: language) else { continue }
                        let line = TextLine.make(name, rule.font)
                        for part in feature.parts {
                            for spot in spots(on: part.map(world), width: line.width) where wide.contains(spot.center) {
                                let own = CGPoint(x: (spot.center.x - origin.x) / scale, y: (spot.center.y - origin.y) / scale)
                                guard isOwn(own) else { continue }
                                candidates.append(along(line, spot, rule, index, layer.number("rank", of: feature) ?? 0))
                            }
                        }
                    } else if let point = feature.parts.first?.first, isOwn(point) {
                        let anchor = world(point)
                        guard wide.contains(anchor), let name = HikingStyle.name(layer, feature, language: language) else { continue }
                        let elevation = rule.mark == .peak ? layer.number("ele", of: feature) : nil
                        candidates.append(centered(
                            rule.mark == .peak ? HikingStyle.peakLabel(name: name, elevation: elevation) : name,
                            at: anchor, rule, index, rank: layer.number("rank", of: feature) ?? 100, elevation: elevation ?? 0
                        ))
                    }
                }
            }
        }
        var placed: [Label] = []
        for label in candidates.sorted(by: { $0.priority < $1.priority }) where !placed.contains(where: { $0.box.intersects(label.box) }) {
            placed.append(label)
        }
        return placed.filter { $0.box.intersects(area) }
    }

    private static func centered(_ text: String, at anchor: CGPoint, _ rule: HikingStyle.LabelRule, _ index: Int, rank: Double, elevation: Double) -> Label {
        let lines = wrap(text).map { TextLine.make($0, rule.font) }
        let width = lines.map(\.width).max() ?? 0
        let height = CGFloat(lines.count) * rule.font.size * 1.2
        var box = CGRect(x: anchor.x - width / 2, y: anchor.y - height / 2, width: width, height: height)
        if rule.mark != nil {
            box.origin.y = anchor.y + markRadius
            box = box.union(CGRect(x: anchor.x - markRadius, y: anchor.y - markRadius, width: 2 * markRadius, height: 2 * markRadius))
        }
        return Label(
            lines: lines, mark: rule.mark, color: rule.color, anchor: anchor, angle: 0, box: box.insetBy(dx: -3, dy: -2),
            priority: .init(rule: index, rank: rank, height: -elevation, x: anchor.x, y: anchor.y, text: text)
        )
    }

    private static func along(_ line: TextLine, _ spot: Spot, _ rule: HikingStyle.LabelRule, _ index: Int, _ rank: Double) -> Label {
        let (w, h) = (line.width, rule.font.size * 1.2)
        let (c, s) = (abs(cos(spot.angle)), abs(sin(spot.angle)))
        let size = CGSize(width: w * c + h * s, height: w * s + h * c)
        let box = CGRect(x: spot.center.x - size.width / 2, y: spot.center.y - size.height / 2, width: size.width, height: size.height)
        return Label(
            lines: [line], mark: nil, color: rule.color, anchor: spot.center, angle: spot.angle, box: box.insetBy(dx: -2, dy: -2),
            priority: .init(rule: index, rank: rank, height: 0, x: spot.center.x, y: spot.center.y, text: line.text)
        )
    }

    /// Coupe un nom long aux espaces, vers 15 caractères par ligne.
    static func wrap(_ text: String, limit: Int = 15) -> [String] {
        var lines: [String] = []
        for word in text.split(separator: " ") {
            if let last = lines.last, last.count + word.count < limit {
                lines[lines.count - 1] = "\(last) \(word)"
            } else {
                lines.append(String(word))
            }
        }
        return lines
    }

    private struct Spot {
        let center: CGPoint
        let angle: CGFloat
    }

    /// Endroits presque droits d'une route où son nom tient, espacés de `lineRepeat`.
    private static func spots(on points: [CGPoint], width: CGFloat) -> [Spot] {
        var lengths: [CGFloat] = [0]
        for (a, b) in zip(points, points.dropFirst()) { lengths.append(lengths[lengths.count - 1] + hypot(b.x - a.x, b.y - a.y)) }
        guard let total = lengths.last, total >= width + 8 else { return [] }
        func point(at distance: CGFloat) -> CGPoint {
            let i = max(1, lengths.firstIndex { $0 >= distance } ?? lengths.count - 1)
            let step = lengths[i] - lengths[i - 1]
            let t = step > 0 ? (distance - lengths[i - 1]) / step : 0
            return CGPoint(x: points[i - 1].x + t * (points[i].x - points[i - 1].x), y: points[i - 1].y + t * (points[i].y - points[i - 1].y))
        }
        let count = max(1, Int(total / lineRepeat))
        return (0..<count).compactMap { k in
            let middle = total * (CGFloat(k) + 0.5) / CGFloat(count)
            let (from, to) = (middle - width / 2, middle + width / 2)
            guard from >= 0, to <= total else { return nil }
            var (a, b) = (point(at: from), point(at: to))
            guard hypot(b.x - a.x, b.y - a.y) > width * 0.97 else { return nil } // trop courbe
            if b.x < a.x { swap(&a, &b) } // jamais à l'envers
            return Spot(center: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), angle: atan2(b.y - a.y, b.x - a.x))
        }
    }
}

/// Une ligne de texte mesurée. La mesure est gardée : les mêmes noms reviennent d'une tuile à l'autre.
final class TextLine: @unchecked Sendable { // immuable ; CTLine se lit de plusieurs fils à la fois
    let text: String
    let width: CGFloat
    private let font: CTFont

    private struct Key: Hashable {
        let text: String
        let font: HikingStyle.Font
    }

    private final class Box: NSObject {
        let key: Key
        init(_ key: Key) { self.key = key }
        override var hash: Int { key.hashValue }
        override func isEqual(_ other: Any?) -> Bool { (other as? Box)?.key == key }
    }

    // NSCache est sûr entre fils.
    nonisolated(unsafe) private static let cache: NSCache<Box, TextLine> = {
        let cache = NSCache<Box, TextLine>()
        cache.countLimit = 4000
        return cache
    }()

    static func make(_ text: String, _ font: HikingStyle.Font) -> TextLine {
        let key = Box(Key(text: text, font: font))
        if let known = cache.object(forKey: key) { return known }
        let line = TextLine(text, font)
        cache.setObject(line, forKey: key)
        return line
    }

    private init(_ text: String, _ style: HikingStyle.Font) {
        self.text = text
        font = Self.ctFont(style)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font]))
        width = CTLineGetTypographicBounds(line, nil, nil, nil)
    }

    private static func ctFont(_ style: HikingStyle.Font) -> CTFont {
        let system = CTFontCreateUIFontForLanguage(.system, style.size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, style.size, nil)
        var traits: [CFString: Any] = [kCTFontWeightTrait: style.weight == .semibold ? 0.3 : 0.23]
        if style.italic { traits[kCTFontSlantTrait] = 0.07 }
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(system), [kCTFontTraitsAttribute: traits] as CFDictionary)
        return CTFontCreateWithFontDescriptor(descriptor, style.size, nil)
    }

    /// Écrit la ligne centrée sur `center`, avec un contour blanc, dans un repère où y descend.
    func draw(in context: CGContext, center: CGPoint, color: CGColor, halo: CGFloat = 2.5) {
        let size = CTFontGetSize(font)
        let baseline = CGPoint(x: center.x - width / 2, y: center.y + (CTFontGetCapHeight(font)) / 2)
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let passes: [[CFString: Any]] = [
            [kCTStrokeWidthAttributeName: halo / size * 100, kCTStrokeColorAttributeName: white],
            [kCTForegroundColorAttributeName: color],
        ]
        context.setLineJoin(.round)
        for pass in passes {
            var attributes: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font]
            for (key, value) in pass { attributes[.init(key as String)] = value }
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = baseline
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes)), context)
        }
    }

    var lineHeight: CGFloat { CTFontGetSize(font) * 1.2 }
}
