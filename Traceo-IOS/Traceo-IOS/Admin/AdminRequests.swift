import MapKit
import SwiftUI
import TraceoKit

/// Demandes des utilisateurs sur les bivouacs et POI communautaires (COM-05), sans motif à donner.
struct AdminRequests: View {
    let model: AdminModel
    @State private var working: String?
    @State private var deletion: AdminRequest?
    @State private var problem: String?

    var body: some View {
        List {
            if let problem = model.problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle")
                    Button("Réessayer") { Task { await model.loadRequests() } }
                }
            }
            ForEach(model.requests ?? []) { request in
                Section { card(request) }
            }
        }
        .overlay {
            if model.requests == nil { if model.problem == nil { ProgressView() } }
            else if model.requests?.isEmpty == true { ContentUnavailableView("Aucune demande en attente", systemImage: "tray") }
        }
        .navigationTitle("Demandes")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.loadRequests() }
        .refreshable { await model.loadRequests() }
        .confirmationDialog("Supprimer « \(deletion?.place.displayName ?? "") » ?", isPresented: Binding { deletion != nil } set: { if !$0 { deletion = nil } }, titleVisibility: .visible, presenting: deletion) { request in
            Button("Supprimer définitivement", role: .destructive) { answer(request, accept: true) }
        } message: { request in
            Text("Accepter la demande de \(name(request)) : le point est supprimé définitivement, avec ses photos ; dans les randonnées qui l'utilisent, il devient une fin d'étape sans bivouac.")
        }
        .failure($problem)
    }

    private func name(_ request: AdminRequest) -> String { request.requester.login ?? String(localized: "Utilisateur supprimé") }

    @ViewBuilder private func card(_ request: AdminRequest) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { model.open(.place(request.place, isMine: false, hikeCount: nil)) } label: {
                HStack(spacing: 12) {
                    Image(uiImage: MarkerArt.image(for: [.place(request.place)])).accessibilityHidden(true)
                    Text(title(request)).font(.headline).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "map").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Ouvrir sur la carte")
            Text([name(request), request.createdAt.map(Figures.date)].compactMap(\.self).joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
            if !request.comment.isEmpty { Text("« \(request.comment) »") }
        }
        switch request.change {
        case .edit(let former, let proposed): ForEach(differences(former, proposed)) { DifferenceRow(difference: $0) }
        case .move(let point): MovePreview(from: request.place.coordinate, to: point)
        case .photo(let id): RequestedPhoto(id: id, place: request.place)
        case .delete: EmptyView()
        }
        HStack(spacing: 12) {
            Button { answer(request, accept: false) } label: { Text("Refuser").frame(maxWidth: .infinity, minHeight: 32) }.buttonStyle(.bordered)
            Button {
                if request.change == .delete { deletion = request } else { answer(request, accept: true) }
            } label: {
                Group { if working == request.id { ProgressView() } else { Text("Accepter").bold() } }.frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(uiColor: .traceoBlue))
        }
        .disabled(working != nil)
    }

    private func title(_ request: AdminRequest) -> LocalizedStringKey {
        let name = request.place.displayName
        return switch request.change {
        case .edit: "Modifier « \(name) »"
        case .move: "Déplacer « \(name) »"
        case .delete: "Supprimer « \(name) »"
        case .photo: "Retirer une photo de « \(name) »"
        }
    }

    private func answer(_ request: AdminRequest, accept: Bool) {
        working = request.id
        Task {
            defer { working = nil }
            do { try await model.answer(request, accept: accept) } catch { problem = message(for: error) }
        }
    }

    private func differences(_ former: PlaceFields, _ proposed: PlaceFields) -> [Difference] {
        func text(_ answer: PlaceFields.Answer) -> String {
            switch answer {
            case .yes: String(localized: "Oui")
            case .no: String(localized: "Non")
            case .unknown: String(localized: "Inconnu")
            }
        }
        func values(_ fields: PlaceFields) -> [String] {
            [fields.name, fields.kind.label, fields.description, fields.remarks, fields.elevation.map { Figures.meters(Double($0)) } ?? "",
             text(fields.water), text(fields.shelter), text(fields.flat), fields.tents.map(String.init) ?? ""]
        }
        let labels = [String(localized: "Nom"), String(localized: "Type"), String(localized: "Description"), String(localized: "Remarques"), String(localized: "Altitude"),
                      String(localized: "Eau"), String(localized: "Abri"), String(localized: "Terrain plat"), String(localized: "Tentes")]
        return zip(labels, zip(values(former), values(proposed))).filter { $1.0 != $1.1 }.map { Difference(label: $0, former: $1.0, proposed: $1.1) }
    }
}

private struct Difference: Identifiable {
    let label, former, proposed: String
    var id: String { label }
}

/// Valeur actuelle, puis valeur proposée.
private struct DifferenceRow: View {
    let difference: Difference

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(difference.label).font(.subheadline.weight(.semibold))
            Text(shown(difference.former)).strikethrough(!difference.former.isEmpty).foregroundStyle(.secondary)
            Text(shown(difference.proposed))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(difference.label)
        .accessibilityValue("Actuellement : \(shown(difference.former)). Proposé : \(shown(difference.proposed)).")
    }

    private func shown(_ text: String) -> String { text.isEmpty ? String(localized: "(vide)") : text }
}

/// Positions actuelle et proposée, avec leur distance.
private struct MovePreview: View {
    let from: Coordinate
    let to: Coordinate

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Map(initialPosition: .region(region), interactionModes: []) {
                Marker("Position actuelle", systemImage: "circle", coordinate: location(from)).tint(.gray)
                Marker("Position proposée", systemImage: "arrow.down", coordinate: location(to)).tint(Color(uiColor: .traceoBlue))
                MapPolyline(coordinates: [location(from), location(to)]).stroke(Color(uiColor: .traceoBlue), style: StrokeStyle(lineWidth: 3, dash: [6, 6]))
            }
            .frame(height: 220)
            .clipShape(.rect(cornerRadius: 12))
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Carte : position actuelle et position proposée")
            Text("À \(distance) de la position actuelle").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var meters: Double { from.distance(to: to) }
    private var distance: String { meters < 1000 ? Figures.meters(meters) : Figures.km(meters) }
    private func location(_ point: Coordinate) -> CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude) }

    private var region: MKCoordinateRegion {
        let center = CLLocationCoordinate2D(latitude: (from.latitude + to.latitude) / 2, longitude: (from.longitude + to.longitude) / 2)
        let span = max(400, meters * 2.4)
        return MKCoordinateRegion(center: center, latitudinalMeters: span, longitudinalMeters: span)
    }
}

private struct RequestedPhoto: View {
    let id: String
    let place: Place
    @Environment(Session.self) private var session
    @State private var image: UIImage?
    @State private var isBroken = false

    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 12)) }
            else if isBroken { Text("Cette photo n'existe plus.").foregroundStyle(.secondary) }
            else { ProgressView() }
        }
        .frame(maxWidth: .infinity, minHeight: 80, maxHeight: 320)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Photo à retirer")
        .task {
            let data = try? await session.guarded { try await $0.photo(id, of: place, size: .full) }
            image = data.flatMap(UIImage.init(data:))
            isBroken = image == nil
        }
    }
}
