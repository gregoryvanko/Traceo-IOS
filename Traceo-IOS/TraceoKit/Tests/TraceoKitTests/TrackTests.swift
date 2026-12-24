import Foundation
import Testing
@testable import TraceoKit

struct TrackTests {
    private struct Point: Decodable { let lat, lon: Double; var at: Coordinate { Coordinate(latitude: lat, longitude: lon) } }
    private struct Step: Decodable {
        struct State: Decodable { let waypoints: [Hike.Waypoint], segments: [Hike.Segment], finalStage: Hike.FinalStage }
        let op: String
        let i: Int?, lat, lon: Double?, mode: Track.Mode?, bivouac: String?, stop: Track.Stop?, name, note: String?
        let from, to: Point?, route: [TrackPoint]?
        let expected: State
        var at: Coordinate { Coordinate(latitude: lat!, longitude: lon!) }
    }

    @Test func `mêmes traces que l'application web après chaque édition`() throws {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/track-edits", withExtension: "json"))
        let steps = try JSONDecoder().decode([Step].self, from: Data(contentsOf: url))
        #expect(steps.count > 200)
        var track = Track()
        for (number, step) in steps.enumerated() {
            track = switch step.op {
            case "add": track.adding(step.at, mode: step.mode!, bivouacID: step.bivouac)
            case "move": track.moving(step.i!, to: step.at)
            case "insert": track.inserting(step.at, inSegment: step.i!)
            case "remove": track.removing(step.i!)
            case "mode": track.setting(step.mode!, ofSegment: step.i!)
            case "reverse": track.reversed()
            case "loop": track.looped(mode: step.mode!)
            case "stop": track.setting(step.stop, at: step.i!, bivouacID: step.bivouac)
            case "text": track.settingText(.init(name: step.name!, note: step.note!), ofStage: step.i!)
            case "removeStage": track.removingStage(step.i!)
            case "route": track.applying(step.route.map { .found($0) } ?? .notFound, to: .init(from: step.from!.at, to: step.to!.at))
            default: throw CocoaError(.coderInvalidValue)
            }
            try #require(track.waypoints == step.expected.waypoints && track.segments == step.expected.segments && track.finalStage == step.expected.finalStage, "pas \(number) : \(step.op)")
            // L'enregistrement redonne la même trace.
            let sent = try JSONDecoder().decode(Step.State.self, from: JSONEncoder().encode(track))
            try #require(sent.waypoints == track.waypoints && sent.segments == track.segments && sent.finalStage == track.finalStage)
        }
    }

    @Test func `relier une seule fois les points hors sentier`() {
        let a = Coordinate(latitude: 50, longitude: 4), b = Coordinate(latitude: 50.01, longitude: 4.01)
        let path = [TrackPoint(a), TrackPoint(Coordinate(latitude: 50.009, longitude: 4.008))]
        let track = Track().adding(a, mode: .routed).adding(b, mode: .routed).applying(.found(path), to: .init(from: a, to: b))
        #expect(track.segments[0].points.count == 3 && track.linkingPoints() == track)
    }

    @Test func `historique`() {
        let a = Coordinate(latitude: 50, longitude: 4)
        var history = TrackHistory(Track(), limit: 3)
        for i in 0..<10 { history.push(history.current.adding(Coordinate(latitude: 50 + Double(i) / 100, longitude: 4), mode: .free)) }
        history.push(history.current)
        var undos = 0
        while history.canUndo { history.undo(); undos += 1 }
        #expect(undos == 3 && history.current.waypoints.count == 7 && history.canRedo)
        history.redo()
        #expect(history.current.waypoints.count == 8)
        history.replace(history.current.adding(a, mode: .free))
        history.push(history.current.adding(a, mode: .free))
        #expect(!history.canRedo)
        history.undo()
        #expect(history.current.waypoints.count == 9)
    }
}

@MainActor struct TrackEditorTests {
    private final class Server {
        var saved: [Track] = [], routed = 0
        var saveError: APIError?, routeError: APIError?
        var bivouacs = "[]", created = "{}"
        var service: TrackEditor.Service {
            var service = TrackEditor.Service { [self] from, to in
                routed += 1
                if let routeError { throw routeError }
                return [TrackPoint(from, elevation: 100), TrackPoint(to, elevation: 150)]
            } save: { [self] track in
                if let saveError { throw saveError }
                saved.append(track)
                let track = String(decoding: try JSONEncoder().encode(track), as: UTF8.self).dropFirst()
                let json = #"{"created":\#(created),"hike":{"id":"h","title":"T","canEdit":true,"bivouacs":\#(bivouacs),\#(track)}"#
                return try JSONDecoder().decode(SavedTrack.self, from: Data(json.utf8))
            }
            service.saveDelay = .milliseconds(20)
            service.retryDelay = .milliseconds(20)
            return service
        }
    }
    private func at(_ i: Int) -> Coordinate { Coordinate(latitude: 50 + Double(i) / 100, longitude: 4) }
    private func editor(_ server: Server, _ json: String = #"{"id":"h","title":"T","canEdit":true}"#) throws -> TrackEditor {
        TrackEditor(OpenedHike(try JSONDecoder().decode(Hike.self, from: Data(json.utf8))), service: server.service)
    }
    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    @Test func `tracer, calculer, enregistrer une seule fois des gestes rapprochés`() async throws {
        let server = Server(), editor = try editor(server)
        for i in 0..<6 { editor.commit(editor.track.adding(at(i), mode: .routed)) }
        #expect(editor.saveState == .pending && !editor.isSaved)
        try await wait { editor.isSaved && editor.track.pendingLegs.isEmpty }
        await editor.flush()
        #expect(server.routed == 5 && server.saved.count <= 3 && server.saved.last?.segments == editor.track.segments)
        #expect(editor.opened.stats.ascent == 50 && editor.opened.stages.count == 1)
        // Annuler puis rétablir reprend les calculs déjà faits.
        editor.undo(); editor.redo()
        #expect(editor.track.pendingLegs.isEmpty && server.routed == 5)
    }

    @Test func `calcul muet, puis à la demande ; aucun chemin`() async throws {
        let server = Server(), editor = try editor(server)
        server.routeError = .network
        for i in 0..<3 { editor.commit(editor.track.adding(at(i), mode: .routed)) }
        try await wait { editor.isRoutingDown }
        #expect(editor.notice == .routingDown && editor.canRecompute)
        await editor.flush()
        #expect(server.saved.last?.segments.first?.status == .pending)
        server.routeError = .server(status: 422, code: "ROUTE_NOT_FOUND", retryAfter: nil)
        editor.recompute()
        try await wait { editor.track.pendingLegs.isEmpty }
        #expect(editor.track.segments.allSatisfy { $0.mode == .free && $0.status == .notFound } && editor.notice == .routeNotFound && !editor.canRecompute)
    }

    @Test func `coupure : rien n'est perdu, le message part avec elle`() async throws {
        let server = Server(), editor = try editor(server)
        var kept: Track?
        editor.onDraft = { kept = $0 }
        server.saveError = .network
        editor.commit(editor.track.adding(at(0), mode: .free))
        await editor.flush()
        #expect(editor.saveState == .failed && editor.notice == .saveFailed && !editor.isSaved && kept == editor.track)
        editor.commit(editor.track.adding(at(1), mode: .free))
        server.saveError = nil
        try await wait { editor.isSaved }
        #expect(editor.saveState == .saved && editor.notice == nil && server.saved.last?.waypoints.count == 2 && kept == nil)
    }

    @Test func `refus : pas de nouvel essai avant la prochaine modification`() async throws {
        let server = Server(), editor = try editor(server)
        server.saveError = .server(status: 400, code: "PUBLISH_WITHOUT_TRACK", retryAfter: nil)
        editor.commit(editor.track.adding(at(0), mode: .free))
        await editor.flush()
        server.saveError = nil
        try await Task.sleep(for: .milliseconds(100))
        #expect(editor.notice == .publicEmpty && server.saved.isEmpty)
        editor.commit(editor.track.adding(at(1), mode: .free))
        try await wait { editor.isSaved }
        #expect(editor.notice == nil && server.saved.count == 1)
    }

    @Test func `bivouac déplacé ailleurs, recréé, verrouillé`() async throws {
        let server = Server()
        server.bivouacs = #"[{"id":"b2","kind":"bivouac","name":"Lac","lat":50.02,"lon":4,"canMove":false}]"#
        server.created = #"{"b1":"b2"}"#
        let editor = try editor(server, #"{"id":"h","title":"T","canEdit":true,"bivouacs":[{"id":"b1","kind":"bivouac","name":"Lac","lat":50.02,"lon":4,"canMove":true}],"waypoints":[{"lat":50,"lon":4},{"lat":50.01,"lon":4,"stop":"bivouac","bivouac":"b1"},{"lat":50.03,"lon":4}],"segments":[{"mode":"free","coordinates":[[4,50],[4,50.01]]},{"mode":"free","coordinates":[[4,50.01],[4,50.03]]}]}"#)
        #expect(editor.track.waypoints[1].coordinate == at(2) && editor.canMove(1) && editor.canMove(0))
        await editor.flush()
        #expect(server.saved.count == 1 && editor.opened.stages[0].bivouac?.id == "b2" && !editor.canMove(1))
        editor.commit(editor.track.setting(nil, at: 1))
        editor.undo()
        server.created = "{}"
        await editor.flush()
        #expect(server.saved.last?.waypoints[1].bivouacID == "b2")
    }

    @Test func `pas plus de 500 points`() throws {
        let editor = try editor(Server())
        var track = Track()
        for i in 0..<500 { track = track.adding(at(i % 90), mode: .free) }
        editor.commit(track)
        editor.commit(editor.track.adding(at(1), mode: .free))
        #expect(editor.track.waypoints.count == 500 && editor.notice == .tooLarge)
    }

    @Test func `import : choix entre plusieurs traces, puis randonnée`() async throws {
        let client = APIClient(server: .standard, token: "t") { request in
            #expect(request.httpBody == Data("<gpx/>".utf8) && request.httpMethod == "POST")
            let isChosen = request.url!.query()!.contains("tracks=1")
            let body = isChosen ? #"{"hike":{"id":"h","title":"T","mine":true,"canEdit":true}}"# : #"{"error":{"code":"GPX_CHOICE_REQUIRED","message":""},"tracks":[{"index":0,"name":"A","distance":1200},{"index":1,"name":"","distance":5}]}"#
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: isChosen ? 201 : 409, httpVersion: nil, headerFields: nil)!)
        }
        guard case .needsChoice(let tracks) = try await client.importGPX(Data("<gpx/>".utf8), name: "a.gpx", language: "fr") else { Issue.record("choix"); return }
        #expect(tracks.map(\.distance) == [1200, 5])
        guard case .done(let opened) = try await client.importGPX(Data("<gpx/>".utf8), name: "a.gpx", choice: .one(1), into: "h", language: "fr") else { Issue.record("fait"); return }
        #expect(opened.hike.canEdit)
    }
}
