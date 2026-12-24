import CoreGraphics
import Foundation

/// Dessine une tuile du fond « Randonnée » avec Core Graphics.
public enum TileRenderer {
    /// Côté d'une tuile pour la carte, en points : le zoom de MapKit s'y rapporte.
    public static let mapTileSize: CGFloat = 256
    /// Côté d'une tuile dans le repère du dessin. MapKit prend toujours le niveau supérieur, donc affiche une
    /// tuile entre 50 et 100 % de `mapTileSize`. Dessinée pour 180 points (256 / √2), ses noms et ses traits
    /// restent entre 71 et 142 % de la taille voulue, au lieu de tomber à la moitié.
    static let tileSize: CGFloat = 180
    /// Dernier zoom des données : au-delà, elles sont agrandies en restant nettes.
    public static let maxDataZoom = 14

    /// Tuiles de données nécessaires pour dessiner `tile` : la sienne, et les voisines dont un nom déborde.
    public static func dataTiles(for tile: TileID) -> Set<TileID> {
        let zoom = min(tile.z, maxDataZoom)
        let last = (1 << zoom) - 1
        let side = Double(1 << (tile.z - zoom)) // côté d'une tuile de données, en tuiles dessinées
        let reach = Double(LabelLayout.margin / tileSize)
        func range(_ v: Int) -> ClosedRange<Int> {
            let low = Int(((Double(v) - reach) / side).rounded(.down))
            let high = Int(((Double(v) + 1 + reach) / side).rounded(.up)) - 1
            return max(0, low)...min(last, max(0, high))
        }
        return Set(range(tile.y).flatMap { y in range(tile.x).map { TileID(z: zoom, x: $0, y: y) } })
    }

    /// - Parameters:
    ///   - data: tuiles de `dataTiles(for:)` ; celles qui manquent sont laissées vides.
    ///   - scale: pixels par point de l'écran, pour une tuile de `mapTileSize`.
    public static func image(for tile: TileID, data: [TileID: VectorTile], scale: CGFloat, language: String) -> CGImage? {
        let pixels = Int(mapTileSize * scale)
        let scale = CGFloat(pixels) / tileSize
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        // Repère de la tuile : points, origine en haut à gauche.
        context.translateBy(x: 0, y: CGFloat(pixels))
        context.scaleBy(x: scale, y: -scale)
        let area = CGRect(x: 0, y: 0, width: tileSize, height: tileSize)
        context.setFillColor(color(HikingStyle.background))
        context.fill(area)

        let own = tile.ancestor(at: maxDataZoom)
        if let vector = data[own] { paint(vector, own, for: tile, in: context) }

        let origin = CGPoint(x: CGFloat(tile.x) * tileSize, y: CGFloat(tile.y) * tileSize)
        for label in LabelLayout.labels(in: area.offsetBy(dx: origin.x, dy: origin.y), zoom: tile.z, tiles: data, language: language) {
            draw(label, origin: origin, in: context)
        }
        return context.makeImage()
    }

    private static func paint(_ vector: VectorTile, _ id: TileID, for tile: TileID, in context: CGContext) {
        let ratio = 1 << (tile.z - id.z)
        let zoom = Double(tile.z)
        context.setLineCap(.butt)
        context.setLineJoin(.round)
        for rule in HikingStyle.paintRules where tile.z >= rule.minZoom {
            guard let layer = vector.layers[rule.layer] else { continue }
            let scale = tileSize * CGFloat(ratio) / layer.extent
            let transform = CGAffineTransform(
                a: scale, b: 0, c: 0, d: scale,
                tx: -CGFloat(tile.x - id.x * ratio) * tileSize, ty: -CGFloat(tile.y - id.y * ratio) * tileSize
            )
            // Partie de la tuile de données visible ici, avec la place d'un trait large.
            let visible = CGRect(x: -20, y: -20, width: tileSize + 40, height: tileSize + 40).applying(transform.inverted())
            func path(_ feature: VectorTile.Feature, closed: Bool) -> CGPath {
                let path = CGMutablePath()
                for part in feature.parts where part.count > 1 {
                    path.addLines(between: part, transform: transform)
                    if closed { path.closeSubpath() }
                }
                return path
            }
            // Une emprise plate (ligne droite) compte aussi : CGRect.intersects la dirait vide.
            let features = layer.features.lazy.filter { feature in
                let b = feature.bounds
                return b.minX <= visible.maxX && b.maxX >= visible.minX && b.minY <= visible.maxY && b.maxY >= visible.minY && rule.filter(layer, feature)
            }
            switch rule.paint {
            case .fill(let hex):
                context.setFillColor(color(hex))
                for feature in features {
                    context.addPath(path(feature, closed: true))
                    context.fillPath()
                }
            case .line(let hex, let width, let dash):
                context.setStrokeColor(color(hex))
                context.setLineWidth(width(zoom))
                context.setLineDash(phase: 0, lengths: dash)
                for feature in features {
                    context.addPath(path(feature, closed: false))
                    context.strokePath()
                }
            }
        }
        context.setLineDash(phase: 0, lengths: [])
    }

    private static func draw(_ label: Label, origin: CGPoint, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: label.anchor.x - origin.x, y: label.anchor.y - origin.y)
        context.rotate(by: label.angle)
        let height = label.lines.first?.lineHeight ?? 0
        var y = -height * CGFloat(label.lines.count - 1) / 2
        if let mark = label.mark {
            let outline = CGMutablePath()
            outline.addLines(between: mark.outline)
            outline.closeSubpath()
            context.setLineJoin(.round)
            context.setStrokeColor(color(0xFFFFFF))
            context.setLineWidth(2.5)
            context.addPath(outline)
            context.strokePath()
            context.setFillColor(color(label.color))
            context.addPath(outline)
            context.fillPath()
            y = 5 + height / 2
        }
        for line in label.lines {
            line.draw(in: context, center: CGPoint(x: 0, y: y), color: color(label.color))
            y += height
        }
    }

    private static func color(_ hex: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
