import SwiftUI
import TraceoKit
import UIKit

/// Une icône de la carte : départ d'une randonnée, bivouac ou POI.
enum MarkerItem: Equatable {
    case hike(MapHike)
    case place(Place)

    /// Sortes comptées dans un groupe, dans l'ordre d'affichage.
    enum Sort: CaseIterable { case hike, bivouac, poi }

    var id: String {
        switch self {
        case .hike(let hike): "h\(hike.id)"
        case .place(let place): "p\(place.id)"
        }
    }
    var coordinate: Coordinate {
        switch self {
        case .hike(let hike): hike.start
        case .place(let place): place.coordinate
        }
    }
    var sort: Sort {
        switch self {
        case .hike: .hike
        case .place(let place): place.kind == .bivouac ? .bivouac : .poi
        }
    }
    var title: String {
        switch self {
        case .hike(let hike): hike.title
        case .place(let place): place.displayName
        }
    }
}

extension Place.Kind {
    var symbol: String {
        switch self {
        case .bivouac: "tent"
        case .water: "drop"
        case .viewpoint: "eye"
        case .danger: "exclamationmark.triangle"
        }
    }
    var color: UIColor {
        switch self {
        case .bivouac: .traceoBlue
        case .water: UIColor(hex: 0x0288D1)
        case .viewpoint: .traceoInk
        case .danger: UIColor(hex: 0xE65100)
        }
    }
    var label: String {
        switch self {
        case .bivouac: String(localized: "Bivouac")
        case .water: String(localized: "Point d'eau")
        case .viewpoint: String(localized: "Point de vue")
        case .danger: String(localized: "Danger")
        }
    }
}

extension Place { var displayName: String { name.isEmpty ? kind.label : name } }

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    static let traceoBlue = UIColor(hex: 0x1A56DB)
    static let traceoInk = UIColor(hex: 0x111111)
    static let hikeMine = UIColor(hex: 0x9333EA)
    static let hikeOther = UIColor(hex: 0x48627D)
    static let hikeStart = UIColor(hex: 0x2E7D32)
}

/// Dessin des icônes, avec les couleurs de l'application web : la carte reste claire en mode sombre.
enum MarkerArt {
    static let hikeSymbol = "point.bottomleft.forward.to.point.topright.scurvepath"
    static let side = 34.0
    private static let cache = NSCache<NSString, UIImage>()

    static func size(of members: [MarkerItem]) -> CGSize {
        members.count == 1 ? CGSize(width: side, height: side) : groupSize(counts(of: members))
    }

    static func image(for members: [MarkerItem], isSelected: Bool = false, isFanned: Bool = false) -> UIImage {
        guard let first = members.first, members.count == 1 else { return groupImage(counts(of: members)) }
        switch first {
        case .hike(let hike):
            // Dans un éventail, les couleurs sont celles de la pastille du groupe.
            let color: UIColor = hike.isMine || isFanned ? .hikeMine : .hikeOther
            return cached("hike-\(color == .hikeMine)") { disc(symbol: hikeSymbol, fill: color, ink: .white, ring: .white, badge: nil) }
        case .place(let place):
            let color: UIColor = isFanned && place.kind != .bivouac ? .traceoInk : place.kind.color
            let badge: Badge? = switch place.queue ?? place.editQueue { case .waiting: .waiting; case .refused: .refused; case nil: place.isPending ? .hourglass : nil }
            return cached("\(place.kind)-\(isFanned)-\(isSelected)-\(badge.map { "\($0)" } ?? "")") {
                disc(symbol: place.kind.symbol, fill: isSelected ? color : .white, ink: isSelected ? .white : color, ring: isSelected ? .white : color, badge: badge)
            }
        }
    }

    enum End: String { case start, finish, loop }

    /// Départ vert, arrivée noire, ou une pastille mi-verte mi-noire pour une boucle.
    static func image(for end: End) -> UIImage {
        cached("end-\(end)") {
            let box = CGRect(x: 0, y: 0, width: 14, height: 14)
            return UIGraphicsImageRenderer(bounds: box).image { context in
                UIColor.white.setFill()
                UIBezierPath(ovalIn: box).fill()
                UIBezierPath(ovalIn: box.insetBy(dx: 2, dy: 2)).addClip()
                (end == .finish ? UIColor.traceoInk : .hikeStart).setFill()
                context.fill(box)
                if end == .loop {
                    UIColor.traceoInk.setFill()
                    context.fill(CGRect(x: 7, y: 0, width: 7, height: 14))
                }
            }
        }
    }

    /// Lieu trouvé par la recherche.
    static let foundPlace: UIImage = {
        let box = CGRect(x: 0, y: 0, width: 20, height: 20)
        return UIGraphicsImageRenderer(bounds: box).image { _ in
            let ring = UIBezierPath(ovalIn: box.insetBy(dx: 2, dy: 2))
            UIColor.white.setFill()
            ring.fill()
            UIColor(hex: 0xD81B60).setStroke()
            ring.lineWidth = 4
            ring.stroke()
        }
    }()

    /// Endroit touché sur le profil.
    static let cursor: UIImage = {
        let box = CGRect(x: 0, y: 0, width: 20, height: 20)
        return UIGraphicsImageRenderer(bounds: box).image { _ in
            let ring = UIBezierPath(ovalIn: box.insetBy(dx: 2, dy: 2))
            UIColor.white.setFill()
            ring.fill()
            UIColor.traceoBlue.setStroke()
            ring.lineWidth = 4
            ring.stroke()
        }
    }()

    /// Fin d'étape sans bivouac.
    static let stageEnd: UIImage = {
        let box = CGRect(x: 0, y: 0, width: 22, height: 22)
        return UIGraphicsImageRenderer(bounds: box).image { _ in
            let disc = UIBezierPath(ovalIn: box.insetBy(dx: 1, dy: 1))
            UIColor.white.setFill()
            disc.fill()
            UIColor.traceoInk.setStroke()
            disc.lineWidth = 2
            disc.stroke()
            draw("flag.fill", size: 10, color: .traceoInk, center: CGPoint(x: box.midX, y: box.midY))
        }
    }()

    /// Poignée d'un point de passage.
    static func handle(_ style: HandleAnnotation.Style, isChosen: Bool) -> UIImage {
        cached("handle-\(style)-\(isChosen)") {
            let (symbol, color): (String?, UIColor) = switch style {
            case .start: (nil, .hikeStart)
            case .plain: (nil, .traceoBlue)
            case .finish, .loop: (nil, .traceoInk)
            case .end: ("flag.fill", .traceoInk)
            case .bivouac: ("tent", .traceoBlue)
            case .locked: ("tent", .gray)
            }
            let size = (symbol == nil ? 20.0 : 28) + (isChosen ? 6 : 0)
            let box = CGRect(x: 0, y: 0, width: size, height: size)
            return UIGraphicsImageRenderer(bounds: box.insetBy(dx: -4, dy: -4)).image { context in
                let disc = UIBezierPath(ovalIn: box.insetBy(dx: 1.5, dy: 1.5))
                context.cgContext.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.4).cgColor)
                (isChosen ? color : .white).setFill()
                disc.fill()
                context.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
                (isChosen ? UIColor.white : color).setStroke()
                disc.lineWidth = 3
                disc.stroke()
                let ink: UIColor = isChosen ? .white : color
                if let symbol { draw(symbol, size: 12, color: ink, center: CGPoint(x: box.midX, y: box.midY)) }
                if style == .start || style == .finish || style == .loop {
                    // Boucle : mi-verte, mi-noire.
                    ink.setFill()
                    UIBezierPath(ovalIn: box.insetBy(dx: size / 3.2, dy: size / 3.2)).fill()
                    if style == .loop {
                        UIColor.hikeStart.setFill()
                        UIBezierPath(arcCenter: CGPoint(x: box.midX, y: box.midY), radius: size / 2 - size / 3.2, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true).fill()
                    }
                }
                guard style == .locked else { return }
                let badge = CGRect(x: size - 12, y: size - 12, width: 15, height: 15)
                UIColor.white.setFill()
                UIBezierPath(ovalIn: badge).fill()
                draw("lock.fill", size: 8, color: .traceoInk, center: CGPoint(x: badge.midX, y: badge.midY))
            }
        }
    }

    static let reticle: UIImage = {
        let box = CGRect(x: 0, y: 0, width: 56, height: 56)
        return UIGraphicsImageRenderer(bounds: box).image { _ in
            for (color, width) in [(UIColor.white, 5.0), (.traceoInk, 2)] {
                let lines = UIBezierPath()
                for (dx, dy) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] {
                    lines.move(to: CGPoint(x: 28 + dx * 6, y: 28 + dy * 6))
                    lines.addLine(to: CGPoint(x: 28 + dx * 25, y: 28 + dy * 25))
                }
                lines.append(UIBezierPath(ovalIn: box.insetBy(dx: 26.5, dy: 26.5)))
                color.setStroke()
                lines.lineWidth = width
                lines.lineCapStyle = .round
                lines.stroke()
            }
        }
    }()

    // MARK: Dessin

    private static func cached(_ key: String, _ draw: () -> UIImage) -> UIImage {
        if let image = cache.object(forKey: key as NSString) { return image }
        let image = draw()
        cache.setObject(image, forKey: key as NSString)
        return image
    }

    /// Pas encore public ; en attente d'envoi ; refusé par le serveur.
    private enum Badge { case hourglass, waiting, refused }

    private static func disc(symbol: String, fill: UIColor, ink: UIColor, ring: UIColor, badge: Badge?) -> UIImage {
        let box = CGRect(x: 0, y: 0, width: side, height: side)
        return UIGraphicsImageRenderer(bounds: box.insetBy(dx: -4, dy: -4)).image { context in
            let circle = UIBezierPath(ovalIn: box.insetBy(dx: 1, dy: 1))
            context.cgContext.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.35).cgColor)
            fill.setFill()
            circle.fill()
            context.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
            ring.setStroke()
            circle.lineWidth = 2
            circle.stroke()
            draw(symbol, size: 15, color: ink, center: CGPoint(x: box.midX, y: box.midY))
            guard let badge else { return }
            let corner = CGRect(x: side - 13, y: side - 13, width: 16, height: 16)
            let (symbol, fill, ink): (String, UIColor, UIColor) = switch badge {
            case .hourglass: ("hourglass", .white, .traceoInk)
            case .waiting: ("arrow.up", .traceoBlue, .white)
            case .refused: ("exclamationmark", UIColor(hex: 0xC62828), .white)
            }
            fill.setFill()
            UIBezierPath(ovalIn: corner).fill()
            (badge == .hourglass ? UIColor.black.withAlphaComponent(0.35) : .white).setStroke()
            UIBezierPath(ovalIn: corner.insetBy(dx: 0.5, dy: 0.5)).stroke()
            draw(symbol, size: 9, color: ink, center: CGPoint(x: corner.midX, y: corner.midY))
        }
    }

    private static func draw(_ symbol: String, size: Double, color: UIColor, center: CGPoint) {
        let configuration = UIImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        guard let image = UIImage(systemName: symbol, withConfiguration: configuration)?.withTintColor(color, renderingMode: .alwaysOriginal) else { return }
        image.draw(in: CGRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2, width: image.size.width, height: image.size.height))
    }

    // MARK: Groupe : une pastille, une ligne par sorte présente

    private static let font = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .bold)
    private static let lineHeight = 18.0

    private static func counts(of members: [MarkerItem]) -> [(sort: MarkerItem.Sort, count: Int)] {
        MarkerItem.Sort.allCases.map { sort in (sort, members.count { $0.sort == sort }) }.filter { $0.1 > 0 }
    }

    private static func groupSize(_ counts: [(sort: MarkerItem.Sort, count: Int)]) -> CGSize {
        let digits = counts.map { String($0.count).count }.max() ?? 1
        return CGSize(width: 42 + 9 * Double(digits), height: max(side, 10 + lineHeight * Double(counts.count)))
    }

    private static func groupImage(_ counts: [(sort: MarkerItem.Sort, count: Int)]) -> UIImage {
        cached("group-\(counts.map { "\($0.sort)\($0.count)" })") {
            let box = CGRect(origin: .zero, size: groupSize(counts))
            return UIGraphicsImageRenderer(bounds: box.insetBy(dx: -4, dy: -4)).image { context in
                let pill = UIBezierPath(roundedRect: box.insetBy(dx: 1, dy: 1), cornerRadius: 15)
                context.cgContext.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.35).cgColor)
                UIColor.white.setFill()
                pill.fill()
                context.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
                UIColor.traceoInk.setStroke()
                pill.lineWidth = 2
                pill.stroke()
                var y = box.midY - lineHeight * Double(counts.count - 1) / 2
                for (sort, count) in counts {
                    let (symbol, color): (String, UIColor) = switch sort {
                    case .hike: (hikeSymbol, .hikeMine)
                    case .bivouac: (Place.Kind.bivouac.symbol, .traceoBlue)
                    case .poi: ("mappin", .traceoInk)
                    }
                    let text = NSAttributedString(string: String(count), attributes: [.font: font, .foregroundColor: color])
                    let width = text.size()
                    text.draw(at: CGPoint(x: box.maxX - 29 - width.width, y: y - width.height / 2))
                    draw(symbol, size: 12, color: color, center: CGPoint(x: box.maxX - 18, y: y))
                    y += lineHeight
                }
            }
        }
    }
}
