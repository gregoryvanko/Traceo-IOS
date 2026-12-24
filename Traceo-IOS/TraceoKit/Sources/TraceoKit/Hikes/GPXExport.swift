import Foundation

/// Fichier GPX 1.1 fait sur l'appareil (C-14) : le même que celui du serveur. Port de public/js/gpx-export.js.
/// GPX standard, sans extension ; les bivouacs des étapes en `wpt`, aucun POI.
public enum GPXExport {
    private static let notice = "© contributeurs OpenStreetMap (ODbL)"

    /// `stage` : une étape seule, ou toute la randonnée. `nil` : cette étape n'existe pas. Le format en plusieurs
    /// fichiers demande le serveur.
    public static func file(_ opened: OpenedHike, places: [PlaceSheet], format: GPXFormat, stage: Int?, language: String, time: Date = .now) -> DownloadedFile? {
        let sheets = Dictionary(places.map { ($0.place.id, $0) }) { first, _ in first }
        let hike = opened.hike, isEnglish = language == "en"
        let title = hike.title.isEmpty ? (isEnglish ? "Hike" : "Randonnée") : hike.title
        func name(_ stage: Stage) -> String { stage.name.isEmpty ? "\(isEnglish ? "Stage" : "Étape") \(stage.index + 1)" : stage.name }
        /// Bivouacs du début et de la fin d'une étape.
        func bivouacs(_ index: Int) -> [Waypoint] {
            let ends = [0] + hike.waypoints.indices.dropFirst().dropLast().filter { hike.waypoints[$0].stop != nil } + [hike.waypoints.count - 1]
            return [ends[index], ends[index + 1]].compactMap { at in
                let point = hike.waypoints[at]
                guard point.stop == .bivouac, let id = point.bivouacID else { return nil }
                return Waypoint(id: id, at: point.coordinate, sheet: sheets[id])
            }
        }
        func track(_ name: String, _ note: String, _ stages: [Stage]) -> String {
            var lines = ["  <trk>", "    <name>\(escape(name))</name>"]
            if !note.isEmpty { lines.append("    <desc>\(escape(note))</desc>") }
            for piece in stages.flatMap({ pieces(opened.profile, $0.range) }) {
                lines.append("    <trkseg>")
                lines += piece.map(point)
                lines.append("    </trkseg>")
            }
            return (lines + ["  </trk>"]).joined(separator: "\n")
        }
        let slug = slug(title), stages = opened.stages
        if let stage {
            guard stages.indices.contains(stage) else { return nil }
            let chosen = stages[stage]
            let text = document("\(title) : \(name(chosen))", chosen.note, bivouacs(stage), track(name(chosen), chosen.note, [chosen]), time)
            return DownloadedFile(name: "\(slug)-\(String(format: "%02d", stage + 1)).gpx", data: Data(text.utf8))
        }
        let body = format == .segments ? track(title, hike.description, stages) : stages.map { track(name($0), $0.note, [$0]) }.joined(separator: "\n")
        return DownloadedFile(name: "\(slug).gpx", data: Data(document(title, hike.description, stages.indices.flatMap(bivouacs), body, time).utf8))
    }

    private struct Waypoint { let id: String, at: Coordinate, sheet: PlaceSheet? }

    /// Une portion par morceau de trace : un transport la coupe.
    private static func pieces(_ profile: ElevationProfile, _ range: ClosedRange<Int>) -> [[ElevationProfile.Point]] {
        var pieces: [[ElevationProfile.Point]] = [[]]
        for index in range {
            if profile.points[index].isAfterJump, index > range.lowerBound { pieces.append([]) }
            pieces[pieces.count - 1].append(profile.points[index])
        }
        return pieces.filter { !$0.isEmpty }
    }

    private static func point(_ point: ElevationProfile.Point) -> String {
        "      <trkpt lat=\"\(number(point.coordinate.latitude, 7))\" lon=\"\(number(point.coordinate.longitude, 7))\">\(point.elevation.map { "<ele>\(number($0, 1))</ele>" } ?? "")</trkpt>"
    }

    private static func waypoint(_ point: Waypoint) -> String {
        func text(_ tag: String, _ value: String?) -> String? {
            let value = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return value.isEmpty ? nil : "    <\(tag)>\(escape(value))</\(tag)>"
        }
        let name = point.sheet?.place.name ?? ""
        return [
            "  <wpt lat=\"\(number(point.at.latitude, 7))\" lon=\"\(number(point.at.longitude, 7))\">",
            point.sheet?.place.elevation.map { "    <ele>\(number($0, 1))</ele>" },
            "    <name>\(escape(name.isEmpty ? "Bivouac" : name))</name>",
            text("cmt", point.sheet?.fields.remarks), text("desc", point.sheet?.fields.description),
            "    <sym>Campground</sym>", "    <type>bivouac</type>", "  </wpt>",
        ].compactMap(\.self).joined(separator: "\n")
    }

    private static func document(_ name: String, _ description: String, _ waypoints: [Waypoint], _ body: String, _ time: Date) -> String {
        var seen: Set<String> = []
        let date = time.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .omitted))
        return ([
            #"<?xml version="1.0" encoding="UTF-8"?>"#,
            #"<gpx version="1.1" creator="Traceo" xmlns="http://www.topografix.com/GPX/1/1" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:schemaLocation="http://www.topografix.com/GPX/1/1 http://www.topografix.com/GPX/1/1/gpx.xsd">"#,
            "  <metadata>", "    <name>\(escape(name))</name>", description.isEmpty ? nil : "    <desc>\(escape(description))</desc>",
            "    <copyright author=\"\(escape(notice))\">", "      <license>https://opendatacommons.org/licenses/odbl/</license>", "    </copyright>",
            "    <time>\(date)</time>", "  </metadata>",
        ] + waypoints.filter { seen.insert($0.id).inserted }.map(waypoint) + [body.isEmpty ? nil : body, "</gpx>"])
            .compactMap(\.self).joined(separator: "\n")
    }

    /// Nombre écrit comme en JavaScript : arrondi, sans zéros inutiles.
    private static func number(_ value: Double, _ digits: Int) -> String {
        var text = String(format: "%.\(digits)f", value) // avec une langue, l'arrondi diffère de JavaScript
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    private static func escape(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "&": result += "&amp;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            // Caractères de contrôle interdits en XML 1.0.
            case "\u{0}"..."\u{8}", "\u{B}", "\u{C}", "\u{E}"..."\u{1F}": break
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func slug(_ title: String) -> String {
        let plain = title.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !("\u{300}"..."\u{36F}").contains($0) }
        var slug = ""
        for scalar in plain {
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) { slug.unicodeScalars.append(scalar) } else if !slug.hasSuffix("-") { slug += "-" }
        }
        slug = String(slug.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(60))
        return slug.isEmpty ? "traceo" : slug
    }
}
