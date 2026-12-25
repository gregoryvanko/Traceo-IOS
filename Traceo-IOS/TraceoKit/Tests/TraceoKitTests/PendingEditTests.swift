import Foundation
import Testing
@testable import TraceoKit

/// Fiches de points du serveur modifiées sans réseau.
@MainActor struct PendingEditTests {
    private final class Server {
        var sheet: PlaceSheet
        var isOnline = true
        var failures: [any Error] = []
        var updated: [PlaceFields] = [], proposed: [PlaceFields] = []
        var outcomes: [PendingEdits.Outcome] = [], refused: [String] = []
        var onCall: () -> Void = {}
        init(_ sheet: PlaceSheet) { self.sheet = sheet }
        func answer() throws { onCall(); if !failures.isEmpty { throw failures.removeFirst() } }
    }

    private static func sheet(name: String = "Lac", remarks: String = "", canEdit: Bool, requests: String = "[]") throws -> PlaceSheet {
        try JSONDecoder().decode(PlaceSheet.self, from: Data(#"{"id":"b","kind":"bivouac","name":"\#(name)","lat":50.1,"lon":4.6,"elevation":212,"creator":{"id":"alice","login":"alice"},"remarks":"\#(remarks)","canEdit":\#(canEdit),"requests":\#(requests)}"#.utf8))
    }
    private static let mine = #"[{"id":"r","kind":"edit","mine":true}]"#

    private func setup(_ server: Server, file: URL = .temporaryDirectory.appending(path: "edits-\(UUID().uuidString).json")) -> PendingEdits {
        var service = PendingEdits.Service { _, _ in server.sheet } update: { sheet, fields in
            server.updated.append(fields)
            try server.answer()
            return sheet
        } propose: { _, fields, _ in
            server.proposed.append(fields)
            try server.answer()
        }
        service.retryDelay = .milliseconds(5)
        let edits = PendingEdits(file: file, service: service) { server.isOnline }
        edits.userID = "alice"
        edits.onSent = { server.outcomes.append($1) }
        edits.onRefused = { server.refused.append($0.refusal?.code ?? "") }
        return edits
    }
    private func renamed(_ sheet: PlaceSheet, _ name: String) -> PlaceFields { var fields = sheet.fields; fields.name = name; return fields }

    @Test func `gardée après la fermeture, montrée, puis envoyée sans effacer le changement d'un autre`() async throws {
        let file = URL.temporaryDirectory.appending(path: "edits-\(UUID().uuidString).json"), copy = try Self.sheet(canEdit: false)
        let server = Server(try Self.sheet(remarks: "Gelé", canEdit: true))
        server.isOnline = false
        let first = setup(server, file: file)
        try first.save(renamed(copy, "Lac noir"), of: copy, hikeID: "h")
        await first.sync()
        #expect(server.updated.isEmpty)
        let second = setup(server, file: file)
        let shown = second.apply(to: copy)
        #expect(shown.place.name == "Lac noir" && shown.fields.name == "Lac noir" && shown.place.editQueue == .waiting && shown.place.queue == nil)
        server.isOnline = true
        await second.sync()
        #expect(server.updated.map(\.name) == ["Lac noir"] && server.updated.map(\.remarks) == ["Gelé"] && second.list.isEmpty)
        #expect(setup(server, file: file).list.isEmpty)
    }

    @Test func `point devenu public : une demande, une seule même si la réponse se perd`() async throws {
        let copy = try Self.sheet(canEdit: false), server = Server(copy), edits = setup(server)
        server.failures = [APIError.network]
        server.onCall = { server.sheet = try! Self.sheet(canEdit: false, requests: Self.mine) }
        try edits.save(renamed(copy, "Lac noir"), of: copy, hikeID: nil)
        await edits.sync()
        #expect(edits.list.count == 1)
        for _ in 0..<200 where !edits.list.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(server.proposed.count == 1 && server.updated.isEmpty && server.outcomes == [.proposed] && edits.list.isEmpty)
    }

    @Test func `refusée : gardée avec la raison, renvoyée sur demande`() async throws {
        let copy = try Self.sheet(canEdit: false), server = Server(copy), edits = setup(server)
        server.failures = [APIError.server(status: 409, code: "REQUEST_PENDING", retryAfter: nil)]
        try edits.save(renamed(copy, "Lac noir"), of: copy, hikeID: nil)
        await edits.sync()
        #expect(server.refused == ["REQUEST_PENDING"] && edits.apply(to: copy.place).editQueue == .refused)
        await edits.sync()
        #expect(server.proposed.count == 1)
        try edits.resend("b")
        await edits.sync()
        #expect(server.proposed.count == 2 && edits.list.isEmpty)
    }

    @Test func `point supprimé : abandonnée ; fiche d'origine rétablie : rien à envoyer`() async throws {
        let copy = try Self.sheet(canEdit: true), server = Server(copy), edits = setup(server)
        server.failures = [APIError.server(status: 404, code: "BIVOUAC_NOT_FOUND", retryAfter: nil)]
        try edits.save(renamed(copy, "Lac noir"), of: copy, hikeID: nil)
        await edits.sync()
        #expect(server.outcomes == [.gone] && edits.list.isEmpty)
        try edits.save(renamed(copy, "Lac noir"), of: copy, hikeID: nil)
        try edits.save(copy.fields, of: copy, hikeID: nil)
        #expect(edits.list.isEmpty)
    }

    @Test func `retour en arrière pendant l'envoi : il part aussi`() async throws {
        let copy = try Self.sheet(canEdit: true), server = Server(copy), edits = setup(server)
        server.onCall = {
            guard server.updated.count == 1 else { return }
            server.sheet = try! Self.sheet(name: "Lac noir", canEdit: true)
            try! edits.save(copy.fields, of: copy, hikeID: nil)
        }
        try edits.save(renamed(copy, "Lac noir"), of: copy, hikeID: nil)
        await edits.sync()
        #expect(server.updated.map(\.name) == ["Lac noir", "Lac"] && edits.list.isEmpty)
    }

    @Test func `point récent d'un autre : ouvert aux demandes dès la date de partage`() throws {
        func sheet(_ rest: String) throws -> PlaceSheet {
            try JSONDecoder().decode(PlaceSheet.self, from: Data(#"{"id":"b","kind":"water","name":"Source","lat":50.1,"lon":4.6,"readOnly":true,\#(rest)}"#.utf8))
        }
        let recent = try sheet(#""pending":true,"communityAt":"2026-12-26T21:00:00.000Z""#), date = try #require(recent.communityAt)
        #expect(!recent.isShared(at: date - 1) && recent.isShared(at: date))
        #expect(try sheet(#""pending":false"#).isShared() && !sheet(#""pending":true"#).isShared())
    }

    @Test func `un autre compte ne voit, n'envoie ni n'efface ces modifications`() async throws {
        let copy = try Self.sheet(canEdit: true), server = Server(copy), edits = setup(server)
        try edits.save(renamed(copy, "Lac noir"), of: copy, hikeID: nil)
        edits.userID = "bob"
        await edits.sync()
        edits.clear()
        #expect(edits.list.isEmpty && server.updated.isEmpty && edits.apply(to: copy) == copy)
        edits.userID = "alice"
        #expect(edits.list.count == 1)
    }
}
