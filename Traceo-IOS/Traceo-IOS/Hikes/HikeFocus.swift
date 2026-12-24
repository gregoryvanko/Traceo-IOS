import Observation
import TraceoKit

/// Ce que l'on regarde dans une randonnée ouverte : une étape, un endroit du profil. Partagé par le profil,
/// la liste des étapes et la carte.
@Observable final class HikeFocus {
    let opened: OpenedHike
    /// Étape mise en évidence (A-44).
    private(set) var stage: Stage?
    /// Point du profil touché, montré sur la trace, et inversement (A-33).
    var cursor: Int?

    init(_ opened: OpenedHike) { self.opened = opened }

    /// Toucher à nouveau l'étape annule sa mise en évidence.
    func toggle(_ stage: Stage) {
        self.stage = self.stage == stage ? nil : stage
        cursor = nil
    }

    var cursorPoint: ElevationProfile.Point? { cursor.map { opened.profile.points[$0] } }
}
