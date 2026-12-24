import Foundation

/// Trace en cours d'édition : port de public/js/track-model.js. Chaque opération donne une nouvelle trace,
/// ce qui rend l'annulation simple ; les segments inchangés partagent leurs points.
public struct Track: Equatable, Sendable {
    public typealias Mode = Hike.Segment.Mode
    public typealias Stop = Hike.Waypoint.Stop
    public typealias StageText = Hike.FinalStage

    public private(set) var waypoints: [Hike.Waypoint] = []
    /// Le segment `i` relie les points `i` et `i + 1`.
    public private(set) var segments: [Hike.Segment] = []
    /// Nom et note de la dernière étape, quand le dernier point n'a pas d'arrêt.
    public private(set) var finalStage = StageText.empty

    /// Limite du serveur.
    public static let maxWaypoints = 500
    /// A-27 : au-delà, un point hors sentier est relié au sentier en ligne droite.
    static let linkMinMeters = 10.0

    public init() {}

    public init(_ hike: Hike) {
        (waypoints, segments, finalStage) = (hike.waypoints, hike.segments, hike.finalStage)
    }

    // MARK: Points

    /// A-11 : ajoute un point à la fin ; le premier est le départ.
    public func adding(_ point: Coordinate, mode: Mode, bivouacID: String? = nil) -> Track {
        var track = self
        let added = Hike.Waypoint(point, stop: bivouacID == nil ? nil : .bivouac, bivouacID: bivouacID)
        if let last = waypoints.last { track.segments.append(.straight(last.coordinate, added.coordinate, mode)) }
        track.waypoints.append(added)
        return track
    }

    /// A-15 : le point garde son arrêt, les segments voisins gardent leur mode et sont recalculés.
    public func moving(_ index: Int, to point: Coordinate) -> Track {
        var track = self
        track.waypoints[index].coordinate = point
        for i in [index - 1, index] where segments.indices.contains(i) { track.straighten(i, segments[i].mode) }
        return track
    }

    /// A-16 : les deux moitiés gardent le mode du segment.
    public func inserting(_ point: Coordinate, inSegment index: Int) -> Track {
        var track = self
        let mode = segments[index].mode
        track.waypoints.insert(Hike.Waypoint(point), at: index + 1)
        track.segments.replaceSubrange(index...index, with: [
            .straight(waypoints[index].coordinate, point, mode), .straight(point, waypoints[index + 1].coordinate, mode),
        ])
        return track
    }

    /// A-17 : au milieu, les deux segments fusionnent avec le mode de celui qui arrivait au point.
    public func removing(_ index: Int) -> Track {
        var track = self
        track.waypoints.remove(at: index)
        if index == 0 { track.segments = Array(segments.dropFirst()) }
        else if index == waypoints.count - 1 { track.segments.removeLast() }
        else {
            track.segments.replaceSubrange((index - 1)...index, with: [
                .straight(waypoints[index - 1].coordinate, waypoints[index + 1].coordinate, segments[index - 1].mode),
            ])
        }
        return track
    }

    /// A-14.
    public func setting(_ mode: Mode, ofSegment index: Int) -> Track {
        var track = self
        track.straighten(index, mode)
        return track
    }

    private mutating func straighten(_ index: Int, _ mode: Mode) {
        segments[index] = .straight(waypoints[index].coordinate, waypoints[index + 1].coordinate, mode)
    }

    /// A-19 : les géométries sont retournées sans nouveau calcul ; chaque étape garde son nom et sa note.
    public func reversed() -> Track {
        let texts = stageTexts.reversed()
        var track = Track()
        track.waypoints = waypoints.reversed().map { Hike.Waypoint($0.coordinate, stop: $0.stop, bivouacID: $0.bivouacID) }
        track.segments = segments.reversed().map { Hike.Segment($0.mode, $0.status, $0.points.reversed()) }
        track.setStageTexts(Array(texts))
        return track
    }

    public var canLoop: Bool { waypoints.count >= 2 && waypoints.first?.coordinate != waypoints.last?.coordinate }

    /// A-20 : ajoute le départ comme nouvelle arrivée.
    public func looped(mode: Mode) -> Track { canLoop ? adding(waypoints[0].coordinate, mode: mode) : self }

    // MARK: Étapes

    /// Points qui terminent chaque étape : les arrêts du milieu, puis le dernier point.
    private var stageEnds: [Int] {
        guard !waypoints.isEmpty else { return [] }
        return waypoints.indices.dropFirst().dropLast().filter { waypoints[$0].stop != nil } + [waypoints.count - 1]
    }

    var stageTexts: [StageText] {
        stageEnds.map { index in
            let point = waypoints[index]
            return index == waypoints.count - 1 && point.stop == nil ? finalStage : StageText(name: point.stageName, note: point.stageNote)
        }
    }

    private mutating func setStageTexts(_ texts: [StageText]) {
        for (index, text) in zip(stageEnds, texts) {
            if index == waypoints.count - 1, waypoints[index].stop == nil { finalStage = text } else { waypoints[index].stageText = text }
        }
    }

    /// A-41 : bivouac, fin d'étape sans bivouac ou point simple.
    public func setting(_ stop: Stop?, at index: Int, bivouacID: String? = nil) -> Track {
        guard waypoints.indices.contains(index) else { return self }
        var track = self
        let former = waypoints[index]
        track.waypoints[index].stop = stop
        track.waypoints[index].bivouacID = stop == .bivouac ? bivouacID : nil
        if index == waypoints.count - 1 {
            // Sur le dernier point, le nom et la note de la dernière étape suivent.
            if former.stop == nil, stop != nil {
                track.waypoints[index].stageText = finalStage
                track.finalStage = .empty
            } else if former.stop != nil, stop == nil {
                track.finalStage = former.stageText
                track.waypoints[index].stageText = .empty
            }
        } else if stop == nil {
            track.waypoints[index].stageText = .empty
        }
        return track
    }

    /// A-43.
    public func settingText(_ text: StageText, ofStage index: Int) -> Track {
        var texts = stageTexts
        guard texts.indices.contains(index) else { return self }
        texts[index] = text
        var track = self
        track.setStageTexts(texts)
        return track
    }

    /// A-47 : sans effet s'il n'y a qu'une étape. Au milieu, un saut relie les étapes voisines.
    public func removingStage(_ stage: Int) -> Track {
        let ends = stageEnds
        guard ends.count > 1, ends.indices.contains(stage) else { return self }
        let start = stage == 0 ? 0 : ends[stage - 1], end = ends[stage]
        var track = self
        if stage == 0 {
            // Le nouveau départ garde son bivouac, celui de la veille.
            let first = waypoints[end], isBivouac = first.stop == .bivouac
            track.waypoints = [Hike.Waypoint(first.coordinate, stop: isBivouac ? .bivouac : nil, bivouacID: isBivouac ? first.bivouacID : nil)] + waypoints[(end + 1)...]
            track.segments = Array(segments[end...])
        } else if stage == ends.count - 1 {
            track.waypoints = Array(waypoints[...start])
            track.segments = Array(segments[..<start])
        } else {
            let joint = Hike.Waypoint(waypoints[end].coordinate)
            track.waypoints = waypoints[...start] + [joint] + waypoints[(end + 1)...]
            track.segments = segments[..<start] + [.straight(waypoints[start].coordinate, joint.coordinate, .jump)] + segments[end...]
        }
        return track
    }

    // MARK: Calcul des segments

    /// Un résultat ne vaut que pour un segment qui a encore exactement ces extrémités.
    public struct Leg: Hashable, Sendable {
        public let from, to: Coordinate
    }

    public enum Route: Equatable, Sendable {
        case found([TrackPoint])
        /// A-21 : le segment passe en ligne droite, signalé.
        case notFound
    }

    private func leg(_ index: Int) -> Leg { Leg(from: waypoints[index].coordinate, to: waypoints[index + 1].coordinate) }
    private func isPending(_ index: Int) -> Bool { segments[index].mode == .routed && segments[index].status == .pending }

    public var pendingLegs: [Leg] { segments.indices.filter(isPending).map(leg) }

    public func applying(_ route: Route, to leg: Leg) -> Track {
        var track = self
        for index in segments.indices where isPending(index) && self.leg(index) == leg {
            switch route {
            case .notFound: track.segments[index] = Hike.Segment(.free, .notFound, Hike.Segment.straight(leg.from, leg.to, .free).points)
            case .found(let points): track.segments[index] = Hike.Segment(.routed, .computed, Self.linked(points, leg))
            }
        }
        return track
    }

    /// A-27 : prolonge un segment routé jusqu'à ses points hors sentier.
    private static func linked(_ points: [TrackPoint], _ leg: Leg) -> [TrackPoint] {
        guard let first = points.first, let last = points.last else { return Hike.Segment.straight(leg.from, leg.to, .free).points }
        var result = points
        if ElevationProfile.meters(leg.from, first.coordinate) > linkMinMeters { result.insert(TrackPoint(leg.from), at: 0) }
        if ElevationProfile.meters(last.coordinate, leg.to) > linkMinMeters { result.append(TrackPoint(leg.to)) }
        return result
    }

    /// Relie les segments d'une randonnée enregistrée avant la règle A-27.
    public func linkingPoints() -> Track {
        var track = self
        for index in segments.indices where segments[index].mode == .routed && segments[index].status == .computed {
            let points = Self.linked(segments[index].points, leg(index))
            if points.count != segments[index].points.count { track.segments[index] = Hike.Segment(.routed, .computed, points) }
        }
        return track
    }

    /// Ramène chaque point de bivouac sur son bivouac, déplacé ailleurs ou verrouillé.
    func snapped(to bivouacs: [String: Place], resolve: (String) -> String) -> Track {
        var track = self
        for (index, point) in waypoints.enumerated() where point.stop == .bivouac {
            guard let id = point.bivouacID, let place = bivouacs[resolve(id)], place.coordinate != point.coordinate else { continue }
            track = track.moving(index, to: place.coordinate)
        }
        return track
    }

    /// Remplace les identifiants des bivouacs que le serveur a recréés.
    func resolved(_ resolve: (String) -> String) -> Track {
        var track = self
        for index in waypoints.indices { track.waypoints[index].bivouacID = waypoints[index].bivouacID.map(resolve) }
        return track
    }
}

/// Corps de PUT /api/hikes/:id/track.
extension Track: Codable {
    private enum Keys: String, CodingKey { case waypoints, segments, finalStage }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        waypoints = try values.decode([Hike.Waypoint].self, forKey: .waypoints)
        segments = try values.decode([Hike.Segment].self, forKey: .segments)
        finalStage = try values.decode(StageText.self, forKey: .finalStage)
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        try values.encode(waypoints, forKey: .waypoints)
        try values.encode(segments, forKey: .segments)
        try values.encode(finalStage, forKey: .finalStage)
    }
}

/// Annuler et rétablir (A-18), le temps que la randonnée reste ouverte.
public struct TrackHistory: Sendable {
    private var past: [Track] = []
    private var future: [Track] = []
    public private(set) var current: Track
    private let limit: Int

    public init(_ track: Track, limit: Int = 100) {
        current = track
        self.limit = limit
    }

    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }

    /// Action de l'utilisateur.
    public mutating func push(_ track: Track) {
        guard track != current else { return }
        past = (past + [current]).suffix(limit)
        current = track
        future = []
    }

    /// Résultat d'un calcul : ne s'annule pas.
    public mutating func replace(_ track: Track) { current = track }

    public mutating func undo() {
        guard let track = past.popLast() else { return }
        future.append(current)
        current = track
    }

    public mutating func redo() {
        guard let track = future.popLast() else { return }
        past.append(current)
        current = track
    }
}
