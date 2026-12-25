import SwiftUI
import TraceoKit

extension HelpTopic: @retroactive Identifiable {
    public var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .map: "Découvrir la carte"
        case .hike: "Créer une randonnée"
        case .place: "Créer un bivouac ou un POI"
        }
    }

    var symbol: String {
        switch self {
        case .map: "map"
        case .hike: "figure.hiking"
        case .place: "tent"
        }
    }
}

/// Une aide (T-17) : une introduction, puis des sections de boutons ou d'étapes numérotées. Tout bouton ajouté,
/// retiré ou changé de rôle sur la carte ou dans les fiches se répercute ici.
private struct HelpContent {
    struct Row { let symbol: String, title, text: LocalizedStringKey }
    struct Section { let title: LocalizedStringKey; let rows: [Row] }

    let introduction: LocalizedStringKey
    let sections: [Section]

    init(_ topic: HelpTopic) {
        switch topic {
        case .map:
            introduction = "Tout part de la carte. Voici ses boutons et ce qui s'ouvre quand vous touchez un élément. Vous retrouverez cette aide dans l'onglet Compte."
            sections = [
                Section(title: "Les boutons de la carte", rows: [
                    Row(symbol: "list.bullet", title: "Sur la carte", text: "En haut à gauche. La liste des randonnées, bivouacs et POI de la zone visible. Ses filtres agissent aussi sur la carte."),
                    Row(symbol: "magnifyingglass", title: "Rechercher un lieu", text: "En haut. Tapez une ville, un sommet ou un refuge : la carte s'y déplace."),
                    Row(symbol: "square.3.layers.3d", title: "Fond de carte", text: "En bas à gauche. Choisissez entre plan, carte topographique, vue satellite ou carte de randonnée."),
                    Row(symbol: "location", title: "Ma position", text: "En bas à gauche. Centre la carte sur l'endroit où vous êtes."),
                    Row(symbol: "plus", title: "Créer", text: "Une randonnée, un bivouac ou un POI : point d'eau, point de vue, danger. Et l'import d'un fichier GPX."),
                ]),
                Section(title: "Les onglets", rows: [
                    Row(symbol: "chevron.up", title: "Le menu", text: "Sur iPhone, il est caché sur la carte : touchez le bouton en bas au centre pour l'afficher. Il se cache dès que vous touchez la carte."),
                    Row(symbol: "bookmark", title: "Enregistrements", text: "Vos randonnées, les bivouacs et POI que vous avez créés, vos favoris et les randonnées gardées hors ligne."),
                    Row(symbol: "person.crop.circle", title: "Compte", text: "Vos chiffres, votre profil public, l'export de vos données et les aides."),
                    Row(symbol: "magnifyingglass", title: "Rechercher", text: "Les randonnées publiques, les bivouacs et les POI de la communauté, par texte et par filtres."),
                ]),
                Section(title: "Toucher une randonnée", rows: [
                    Row(symbol: "point.topleft.down.to.point.bottomright.curvepath", title: "Une randonnée", text: "Touchez sa trace ou son icône : sa fiche s'ouvre avec sa distance, son dénivelé, son profil et ses étapes. Sur iPhone, faites-la glisser vers le haut pour en voir plus."),
                    Row(symbol: "figure.hiking", title: "Suivre", text: "Sur le terrain : votre position sur la trace, les kilomètres parcourus et restants. Pour vous en servir sans réseau, gardez d'abord la randonnée hors ligne."),
                    Row(symbol: "pencil", title: "Modifier", text: "Sur vos randonnées seulement : change la trace et les étapes."),
                    Row(symbol: "ellipsis", title: "Autres actions", text: "Partager, exporter en GPX, rendre disponible hors ligne, publier, supprimer."),
                ]),
                Section(title: "Toucher un point", rows: [
                    Row(symbol: "tent", title: "Un bivouac ou un POI", text: "Sa fiche s'ouvre : description, informations utiles, photos, et avis pour un bivouac. Ces points viennent de la communauté et ne sont pas vérifiés."),
                    Row(symbol: "star", title: "Favori", text: "L'étoile garde la randonnée publique, le bivouac ou le POI d'un autre dans vos favoris."),
                    Row(symbol: "square.and.arrow.up", title: "Partager", text: "Envoie un lien vers la fiche, lisible sans compte."),
                    Row(symbol: "circle.grid.2x2", title: "Un groupe de points", text: "Une pastille avec des nombres réunit des éléments proches. Touchez-la pour les écarter, ou zoomez."),
                ]),
            ]
        case .hike:
            introduction = "En cinq temps, du titre à la dernière journée. Tout s'enregistre au fur et à mesure et reste privé tant que vous ne publiez pas."
            sections = [
                Section(title: "Comment faire", rows: [
                    Row(symbol: "1.circle", title: "Donnez un titre", text: "La description est facultative. Validez : la randonnée s'ouvre sur la carte, prête à être tracée."),
                    Row(symbol: "2.circle", title: "Posez vos points", text: "Touchez la carte pour le départ, puis pour chaque endroit où passer. La trace suit les sentiers entre deux points."),
                    Row(symbol: "3.circle", title: "Corrigez", text: "Faites glisser un point pour le déplacer. Touchez un point ou la trace pour ouvrir son menu."),
                    Row(symbol: "4.circle", title: "Découpez en jours", text: "Touchez le point où finit une journée, puis choisissez bivouac ou fin d'étape."),
                    Row(symbol: "5.circle", title: "Terminez", text: "Touchez « Terminer ». Le crayon de la fiche permet de reprendre la trace plus tard."),
                ]),
                Section(title: "Les outils de la barre", rows: [
                    Row(symbol: "arrow.uturn.backward", title: "Annuler et rétablir", text: "Revient sur les dernières modifications."),
                    Row(symbol: "line.diagonal", title: "Sentiers ou ligne droite", text: "Choisit comment relier les prochains points. La ligne droite sert là où il n'y a pas de chemin."),
                    Row(symbol: "scope", title: "Réticule", text: "Affiche une croix au centre de la carte pour poser un point avec précision."),
                    Row(symbol: "arrow.left.arrow.right", title: "Inverser le sens", text: "Dans le menu ⋯. L'arrivée devient le départ."),
                    Row(symbol: "arrow.trianglehead.2.clockwise.rotate.90", title: "Boucler", text: "Dans le menu ⋯. Relie l'arrivée au départ."),
                ]),
                Section(title: "Le menu d'un point ou de la trace", rows: [
                    Row(symbol: "tent", title: "Bivouac", text: "L'étape finit ici, sous la tente. Un bivouac existant à moins de 50 m est repris."),
                    Row(symbol: "flag", title: "Fin d'étape", text: "Sans bivouac : refuge, gîte ou véhicule."),
                    Row(symbol: "bus", title: "Saut (transport)", text: "Un trajet en transport : il ne compte ni dans la distance ni dans le dénivelé."),
                    Row(symbol: "trash", title: "Supprimer ce point", text: "La trace est recalculée sans lui."),
                ]),
                Section(title: "Aller plus loin", rows: [
                    Row(symbol: "list.number", title: "Étapes", text: "Donnez un nom et une note à chaque jour, depuis la fiche de la randonnée."),
                    Row(symbol: "square.and.arrow.down", title: "Importer un GPX", text: "Vous avez déjà une trace ? Importez-la avec le bouton +, ou ajoutez-la comme étape depuis le menu ⋯ de la randonnée."),
                    Row(symbol: "globe", title: "Publier", text: "Dans le menu ⋯. Rend la randonnée visible de tous. Il faut une trace et une description."),
                ]),
            ]
        case .place:
            introduction = "Un POI est un point utile en randonnée : eau, point de vue ou danger. Vos points aident ensuite toute la communauté."
            sections = [
                Section(title: "Comment faire", rows: [
                    Row(symbol: "1.circle", title: "Placez-le sur la carte", text: "Déplacez la carte pour amener la croix dessus, puis touchez « Placer ici »."),
                    Row(symbol: "2.circle", title: "Remplissez la fiche", text: "Seul le nom est obligatoire. Pour un bivouac, vous pouvez indiquer l'eau, l'abri, le terrain et le nombre de tentes."),
                    Row(symbol: "3.circle", title: "Enregistrez", text: "Rien n'est créé avant. L'altitude est calculée pour vous."),
                    Row(symbol: "4.circle", title: "Ajoutez des photos", text: "La fiche reste ouverte après l'enregistrement pour cela."),
                ]),
                Section(title: "Quel type choisir ?", rows: [
                    Row(symbol: Place.Kind.bivouac.symbol, title: "Bivouac", text: "Un endroit où passer la nuit sous la tente."),
                    Row(symbol: Place.Kind.water.symbol, title: "Point d'eau", text: "Source, fontaine ou robinet."),
                    Row(symbol: Place.Kind.viewpoint.symbol, title: "Point de vue", text: "Un endroit où s'arrêter pour le paysage."),
                    Row(symbol: Place.Kind.danger.symbol, title: "Danger", text: "Un passage délicat à signaler."),
                ]),
                Section(title: "Bon à savoir", rows: [
                    Row(symbol: "hourglass", title: "Au début, vous seul le voyez", text: "Un sablier le marque, et sa fiche dit jusqu'à quand. Ensuite, il est partagé avec la communauté."),
                    Row(symbol: "pencil", title: "Modifier, déplacer, supprimer", text: "Librement tant que le sablier est là. Ensuite, vos changements sont proposés à l'administrateur."),
                    Row(symbol: "circle.dotted.circle", title: "Pas de doublon", text: "Deux points du même type doivent être à 50 m au moins l'un de l'autre."),
                    Row(symbol: "figure.hiking", title: "Depuis une randonnée", text: "En traçant, touchez un point de la trace pour en faire un bivouac."),
                ]),
            ]
        }
    }
}

/// Contenu d'une aide ; l'avoir montrée suffit pour qu'elle ne s'ouvre plus d'elle-même.
struct HelpPage: View {
    let topic: HelpTopic
    @Environment(Session.self) private var session

    var body: some View {
        let content = HelpContent(topic)
        List {
            Section { Text(content.introduction).listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)) }
            ForEach(content.sections.indices, id: \.self) { index in
                let section = content.sections[index]
                Section(section.title) {
                    ForEach(section.rows.indices, id: \.self) { index in
                        let row = section.rows[index]
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.title).font(.headline)
                                Text(row.text).font(.subheadline).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: row.symbol)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .navigationTitle(topic.title)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { session.helpShown(topic) }
    }
}

/// Aide ouverte d'elle-même.
struct HelpSheet: View {
    let topic: HelpTopic
    var confirm: LocalizedStringKey = "Compris"
    /// `nil` : le bouton ferme la feuille.
    var onEnd: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HelpPage(topic: topic)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(confirm) { if let onEnd { onEnd() } else { dismiss() } } } }
        }
    }
}

/// La première fois, l'aide passe avant le formulaire, dans la même feuille.
struct HelpFirst<Content: View>: View {
    let topic: HelpTopic
    @ViewBuilder let content: Content
    @Environment(Session.self) private var session
    @State private var isRead = false

    var body: some View {
        if isRead || !session.needsHelp(topic) { content } else { HelpSheet(topic: topic, confirm: "Continuer") { isRead = true } }
    }
}

/// « Aide » de l'onglet Compte.
struct HelpList: View {
    var body: some View {
        List(HelpTopic.allCases) { topic in
            NavigationLink { HelpPage(topic: topic) } label: { Label(topic.title, systemImage: topic.symbol) }
        }
        .navigationTitle("Aide")
    }
}

/// CGU-04, PC-03 : information, sans nouvelle acceptation.
struct LegalChangeSheet: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Text("Nos conditions d'utilisation ou notre politique de confidentialité ont été mises à jour.")
                LegalLinks(server: session.server)
            }
            .navigationTitle("Textes mis à jour")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Compris") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
