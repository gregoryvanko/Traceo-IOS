import Foundation
import TraceoKit

/// Chiffres écrits comme dans l'application web : « 12,4 km », « 540 m ».
enum Figures {
    static func km(_ meters: Double) -> String { "\((meters / 1000).formatted(.number.precision(.fractionLength(0...1)))) km" }
    static func meters(_ value: Double) -> String { "\(value.formatted(.number.precision(.fractionLength(0)))) m" }
    static func bytes(_ count: Int) -> String {
        "\((max(0.1, Double(count) / 1e6)).formatted(.number.precision(.fractionLength(0...(count < 10_000_000 ? 1 : 0))))) \(String(localized: "Mo"))"
    }
    static func date(_ date: Date) -> String { date.formatted(.dateTime.day(.twoDigits).month(.twoDigits).year()) }

    /// « AAAA-MM » de l'API : « décembre 2026 ».
    static func month(_ text: String) -> String? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: 15))?.formatted(.dateTime.month(.wide).year())
    }

    /// Distance, D+ et étapes sur une ligne ; sans trace, pas d'étapes (A-70).
    static func line(distance: Double, ascent: Double, stageCount: Int) -> String {
        var parts = [km(distance), "↑ \(meters(ascent))"]
        if stageCount > 0 { parts.append(String(localized: "\(stageCount) étapes")) }
        return parts.joined(separator: " · ")
    }

    static func byline(isMine: Bool, _ login: String?) -> String {
        if isMine { return String(localized: "par moi") }
        return login.map { String(localized: "par \($0)") } ?? String(localized: "par un utilisateur supprimé")
    }
}

extension Stage {
    var displayName: String { name.isEmpty ? String(localized: "Étape \(index + 1)") : name }
}
