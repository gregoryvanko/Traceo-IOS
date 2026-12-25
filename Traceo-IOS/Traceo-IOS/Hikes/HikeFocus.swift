import Foundation
import Observation
import TraceoKit

/// Ce que l'on regarde ou modifie dans une randonnée ouverte : une étape, un endroit du profil, un point.
/// Partagé par le profil, la liste des étapes, la barre d'édition et la carte.
@Observable final class HikeFocus {
    /// Point ou segment touché en édition, dont le menu est ouvert.
    enum Target: Equatable {
        case point(Int)
        case segment(Int, at: Coordinate)
    }

    private var original: OpenedHike
    /// `nil` : randonnée d'un autre, en lecture.
    let editor: TrackEditor?
    private var stageIndex: Int?
    /// Point du profil touché, montré sur la trace, et inversement (A-33).
    var cursor: Int?

    /// A-26 : la trace ne se modifie qu'en mode édition.
    var isEditing = false {
        didSet {
            (target, cursor) = (nil, nil)
            if !isEditing { showsReticle = false }
        }
    }
    var target: Target?
    /// Dans mes favoris (B-41).
    var isFavorite: Bool
    let reviews: ReviewsModel
    /// A-24 : réticule au centre, affiché sur demande.
    var showsReticle = false

    init(_ opened: OpenedHike, editor: TrackEditor? = nil) {
        original = opened
        self.editor = editor
        isFavorite = opened.hike.isFavorite
        reviews = ReviewsModel(.hike(opened.hike.id), summary: opened.hike.reviews)
    }

    var opened: OpenedHike { editor?.opened ?? original }

    /// Bivouac renommé pendant le suivi, où la trace n'a pas d'éditeur.
    func update(_ bivouac: Place) {
        guard editor == nil, original.hike.bivouacs.contains(where: { $0.id == bivouac.id && $0 != bivouac }) else { return }
        original = OpenedHike(original.hike.with(bivouac: bivouac))
    }

    /// Étape mise en évidence (A-44).
    var stage: Stage? {
        guard let stageIndex, opened.stages.indices.contains(stageIndex) else { return nil }
        return opened.stages[stageIndex]
    }

    /// Toucher à nouveau l'étape annule sa mise en évidence.
    func toggle(_ stage: Stage) {
        stageIndex = stageIndex == stage.index ? nil : stage.index
        cursor = nil
    }

    var cursorPoint: ElevationProfile.Point? {
        guard let cursor, opened.profile.points.indices.contains(cursor) else { return nil }
        return opened.profile.points[cursor]
    }

    // MARK: Modifications

    func edit(_ change: (Track) -> Track) {
        guard let editor else { return }
        (target, cursor) = (nil, nil)
        editor.commit(change(editor.track))
    }

    func undo() { (target, cursor) = (nil, nil); editor?.undo() }
    func redo() { (target, cursor) = (nil, nil); editor?.redo() }

    func remove(_ stage: Stage) {
        stageIndex = nil
        edit { $0.removingStage(stage.index) }
    }
}

extension Coordinate {
    /// Six décimales (10 cm), comme l'application web.
    var rounded: Coordinate {
        func round(_ value: Double) -> Double { (value * 1e6).rounded() / 1e6 }
        return Coordinate(latitude: round(latitude), longitude: round(longitude))
    }
}
