import Observation
import SwiftUI
import TraceoKit

/// Avis d'une randonnée publique ou d'un bivouac communautaire, gardés tant que sa fiche est ouverte.
@Observable final class ReviewsModel {
    let target: ReviewTarget
    private(set) var summary: ReviewSummary
    private(set) var mine: Review?
    private(set) var others: [Review] = []
    private(set) var canReview = false
    private(set) var hasMore = false
    private(set) var isLoaded = false
    private(set) var problem: String?
    @ObservationIgnored private var page = 0
    @ObservationIgnored private var request = 0

    init(_ target: ReviewTarget, summary: ReviewSummary) { (self.target, self.summary) = (target, summary) }

    var all: [Review] { (mine.map { [$0] } ?? []) + others }

    func load(_ session: Session, more: Bool = false) async {
        request += 1
        let (current, wanted) = (request, more ? page + 1 : 1)
        problem = nil
        do {
            let answer = try await session.guarded { try await $0.reviews(of: target, page: wanted) }
            guard current == request, !Task.isCancelled else { return }
            let known = Set(more ? others.map(\.id) : [])
            others = (more ? others : []) + answer.reviews.filter { !known.contains($0.id) }
            (summary, mine, canReview, hasMore, page, isLoaded) = (answer.summary, answer.mine, answer.canReview, answer.hasMore, wanted, true)
        } catch {
            if current == request, !Task.isCancelled { problem = message(for: error) }
        }
    }

    func save(_ draft: ReviewDraft, id: String?, _ session: Session) async throws {
        try await session.guarded { try await $0.saveReview(draft, id: id, on: target) }
        await load(session)
    }

    func delete(_ review: Review, _ session: Session) async {
        do {
            try await session.guarded { try await $0.deleteReview(review.id, on: target) }
        } catch let error as APIError where error.code == "REVIEW_NOT_FOUND" {
            // Déjà supprimé ailleurs : le résultat est le même.
        } catch {
            return problem = message(for: error)
        }
        await load(session)
    }
}

/// « ★ 4,3 (12) » ; rien sans avis.
struct RatingBadge: View {
    let summary: ReviewSummary

    var body: some View {
        if let average = summary.average, summary.count > 0 {
            HStack(spacing: 3) {
                Image(systemName: "star.fill").imageScale(.small).foregroundStyle(Color(uiColor: .traceoBlue))
                Text("\(average.formatted(.number.precision(.fractionLength(0...1)))) (\(summary.count.formatted()))").monospacedDigit()
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Note moyenne \(average.formatted(.number.precision(.fractionLength(0...1)))) sur 5, \(summary.count) avis")
        }
    }
}

struct ReviewSection: View {
    let model: ReviewsModel
    @Environment(Session.self) private var session
    @State private var form: Form?
    @State private var deleted: Review?

    private struct Form: Identifiable { let id = UUID(); let review: Review? }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Avis").font(.headline).accessibilityAddTraits(.isHeader)
                RatingBadge(summary: model.summary)
                Spacer(minLength: 0)
                if model.canReview {
                    Button("Donner mon avis", systemImage: "square.and.pencil") { form = Form(review: nil) }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                }
            }
            if let problem = model.problem {
                HStack {
                    Text(problem).foregroundStyle(.secondary)
                    Spacer()
                    Button("Réessayer") { Task { await model.load(session) } }.bold()
                }
            }
            if model.isLoaded {
                if model.all.isEmpty {
                    Text("Aucun avis pour l'instant.").foregroundStyle(.secondary)
                } else if case .bivouac = model.target, let date = model.summary.lastAt.map(Figures.date) {
                    // B-31 : fraîcheur de l'information sur un bivouac.
                    Text("Dernier avis le \(date).").foregroundStyle(.secondary)
                }
                ForEach(model.all) { row($0) }
                if model.hasMore {
                    Button("Afficher plus d'avis") { Task { await model.load(session, more: true) } }.frame(maxWidth: .infinity, minHeight: 44)
                }
            } else if model.problem == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: model.target) { await model.load(session) }
        .sheet(item: $form) { form in ReviewForm(review: form.review, model: model) }
        .confirmationDialog(question, isPresented: Binding { deleted != nil } set: { if !$0 { deleted = nil } }, titleVisibility: .visible, presenting: deleted) { review in
            Button("Supprimer définitivement", role: .destructive) { Task { await model.delete(review, session) } }
        }
    }

    private var question: LocalizedStringKey {
        guard let deleted, !deleted.isMine else { return "Supprimer votre avis ?" }
        return "Supprimer l'avis de « \(deleted.author ?? String(localized: "Utilisateur supprimé")) » ?"
    }

    private func row(_ review: Review) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Stars(rating: review.rating)
                if review.isMine { Text("Mon avis").bold() }
                else { LoginLine(text: review.author ?? String(localized: "Utilisateur supprimé"), login: review.author) }
                Spacer(minLength: 0)
                if review.isMine || review.canDelete {
                    Menu {
                        if review.isMine { Button("Modifier mon avis", systemImage: "pencil") { form = Form(review: review) } }
                        if review.canDelete { Button("Supprimer l'avis", systemImage: "trash", role: .destructive) { deleted = review } }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 32).contentShape(.rect)
                    }
                    .accessibilityLabel("Actions sur l'avis")
                }
            }
            .frame(minHeight: 32)
            // Devant le commentaire, sélectionnable, qui déborde pour le toucher.
            .zIndex(1)
            Text(review.comment).textSelection(.enabled)
            Text(dates(review)).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(review.isMine ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.05), in: .rect(cornerRadius: 14))
    }

    private func dates(_ review: Review) -> String {
        [review.updatedAt.map(Figures.date), review.visitedOn.map { String(localized: "passage le \(Figures.date($0))") }].compactMap(\.self).joined(separator: " · ")
    }
}

private struct Stars: View {
    let rating: Int

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { value in
                Image(systemName: value <= rating ? "star.fill" : "star").foregroundStyle(value <= rating ? Color(uiColor: .traceoBlue) : .secondary)
            }
        }
        .imageScale(.small)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rating) sur 5")
    }
}

/// B-30 : une note et un commentaire, tous deux obligatoires, et un jour de passage facultatif.
private struct ReviewForm: View {
    /// `nil` : nouvel avis.
    let review: Review?
    let model: ReviewsModel
    @Environment(Session.self) private var session
    @State private var draft: ReviewDraft

    init(review: Review?, model: ReviewsModel) {
        (self.review, self.model) = (review, model)
        _draft = State(initialValue: review.map(ReviewDraft.init) ?? ReviewDraft())
    }

    var body: some View {
        FormSheet(title: review == nil ? "Mon avis" : "Modifier mon avis", confirm: "Enregistrer", isValid: draft.isValid, hasChanges: draft != (review.map(ReviewDraft.init) ?? ReviewDraft())) {
            try await model.save(draft, id: review?.id, session)
        } fields: {
            Section("Note") {
                HStack(spacing: 0) {
                    ForEach(1...5, id: \.self) { value in
                        Button { draft.rating = value } label: {
                            Image(systemName: value <= draft.rating ?? 0 ? "star.fill" : "star").font(.title).frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                        .tint(Color(uiColor: .traceoBlue))
                        .accessibilityLabel("\(value) sur 5")
                        .accessibilityAddTraits(value == draft.rating ? .isSelected : [])
                    }
                }
            }
            Section {
                TextField("Commentaire (obligatoire)", text: $draft.comment, axis: .vertical).lineLimit(4...12)
            } footer: {
                if draft.isTooLong { Text("Commentaire trop long : \(ReviewDraft.commentLimit.formatted()) caractères au plus.").foregroundStyle(.red) }
            }
            Section {
                Toggle("Indiquer ma date de passage", isOn: Binding { draft.visitedOn != nil } set: { draft.visitedOn = $0 ? .now : nil })
                if draft.visitedOn != nil {
                    DatePicker("Passage", selection: Binding { draft.visitedOn ?? .now } set: { draft.visitedOn = $0 }, in: ...Date.now, displayedComponents: .date)
                }
            }
        }
    }
}
