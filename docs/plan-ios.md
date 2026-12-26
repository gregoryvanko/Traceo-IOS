# Plan de l'application iOS native Traceo

> Statut : **validé par Gregory le 24/12/2026** (MapKit et les choix recommandés aux autres questions). Lots 0 et 1 faits sur simulateurs ; restent la connexion à `traceo.vanko.be` avec un vrai compte et l'essai sur un vrai iPhone.
> Référence fonctionnelle : les specs `docs/` du dépôt Traceo (web). Les identifiants (`A-xx`, `B-xx`, `C-xx`, `COM-xx`, `ADM-xx`) y renvoient.
> Le dépôt Traceo n'est jamais modifié depuis ce projet : tout besoin côté serveur est listé en section 8.

## 1. Demandes de Gregory (24/12/2026)

- Application **native iOS, uniquement en Swift**.
- **Pas de landing page** : l'application s'ouvre sur l'écran de connexion / création de compte.
- Cet écran a un champ pour **choisir son serveur** ; ici `traceo.vanko.be`.
- La **barre d'onglets en bas** remplace le menu hamburger.
- Écrans optimisés pour **iPhone et iPad**.
- Seul le dossier `Traceo-IOS` est modifié.

## 2. Constats

- Le serveur se prête bien à une app native : tout passe par l'API JSON, avec un jeton `Authorization: Bearer` et des codes d'erreur stables. `https://traceo.vanko.be/api/health` répond (vérifié le 24/12/2026).
- La **logique de trace est dans le client web**, pas sur le serveur : édition, étapes, D+ / D-, position sur la trace, GPX hors ligne. Elle est à réécrire en Swift, avec des résultats **identiques**.
- Le projet Xcode actuel est un modèle vide. Il vise **iOS 27.3**, et son identifiant d'application est provisoire (`devplaceholder…`).
- Sur `traceo.vanko.be`, un bivouac ou un POI devient public **1 h** après sa création (réglage actuel). Les essais de création se feront donc sur un **serveur local**, pas sur celui-ci.

## 3. Navigation

### Onglets

| Onglet | Contenu | Remplace dans le menu web |
|---|---|---|
| **Carte** | Carte plein écran, « Sur la carte », recherche de lieu, bouton **+** (randonnée, bivouac, POI, import GPX) | Créer, panneau de gauche |
| **Enregistrements** | Mes randonnées, mes bivouacs et POI, hors ligne, favoris | Mes enregistrements |
| **Compte** | Mon compte, langue, serveur, aides, textes juridiques, déconnexion ; **Administration** pour l'administrateur | Mon compte, Aide, Administration |
| **Rechercher** | Randonnées publiques, bivouacs et POI communautaires | Rechercher |

- « Créer » est un bouton de la carte, pas un onglet : un onglet mène à un endroit, il ne lance pas une action.
- Rechercher utilise l'onglet de recherche d'iOS, séparé à droite de la barre, sur iPad seulement. Sur iPhone, c'est un onglet comme les autres, pour que la loupe disparaisse quand la barre se réduit (demande de Gregory, 26/12/2026) ; son champ est en haut de l'écran.
- Pendant l'édition et le suivi d'une randonnée, la barre d'onglets est masquée pour laisser la place à la carte.
- **Disposition de la carte** (demande de Gregory, 25/12/2026) : fond de carte et position en bas à gauche, « + » en bas à droite. La mention des cartes est tout en bas, sous la barre d'onglets, au centre si elle tient sur une ligne. Sur iPhone en portrait, le lien « Mentions légales » d'Apple est à sa gauche, sur la même ligne (placé par les marges de la carte), et une fiche ouverte descend juste au-dessus. OpenTopoMap et satellite prennent deux ou trois lignes : elles passent au-dessus de la barre d'onglets quand celle-ci est affichée. Aucune mention ne doit être coupée ni couvrir le lien d'Apple.
- **Barre d'onglets cachée sur la carte de l'iPhone** (solution C choisie par Gregory, 25/12/2026) : un bouton en bas au centre la rappelle et porte le badge de l'onglet Compte. Elle se cache à nouveau au toucher ou au déplacement de la carte, à l'ouverture d'une fiche, et à chaque retour sur la carte. Ne jamais la cacher en quittant la carte : l'onglet suivant n'aurait plus de barre. Sur iPad, la barre est en haut et reste visible.
- **Barre réduite dans les listes** (25/12/2026) : dans Enregistrements, Compte et Rechercher, iOS la réduit pendant un défilement vers le bas (`tabBarMinimizeBehavior`), et la rouvre au toucher.

### iPhone et iPad

| | iPhone | iPad |
|---|---|---|
| Onglets | Barre en bas | Barre du système, transformable en barre latérale |
| Randonnée ouverte | Feuille en bas à trois hauteurs : chiffres, profil, étapes | Panneau latéral, carte toujours visible à côté |
| Fiche d'un bivouac / POI | Feuille en bas | Panneau latéral |
| Listes | Pleine page, puis ouverture sur la carte | Deux colonnes : liste et aperçu |
| Édition | Outils au-dessus de la carte, à portée de pouce | Outils sur le bord, Apple Pencil, souris et raccourcis clavier |

**Attention** : sur iPad, iOS place par défaut la barre d'onglets **en haut**. Je propose de garder ce comportement natif (question 6).

La mise en page suit la **largeur disponible**, pas le modèle : elle vaut aussi pour le multitâche iPad, le paysage et l'iPhone Duo.

### Connexion

Un seul écran, avec « Se connecter » et « Créer un compte » :

- **Serveur** : prérempli avec `traceo.vanko.be`, modifiable, mémorisé. L'app ajoute `https://`, puis vérifie que l'adresse répond comme un serveur Traceo avant d'envoyer un mot de passe. HTTP est refusé, sauf vers une machine locale en développement.
- Connexion : pseudo et mot de passe, remplissage par Mots de passe, blocage de 15 minutes expliqué.
- Inscription : pseudo, e-mail, mot de passe, case CGU non cochée, liens vers les textes **du serveur choisi**.
- Mot de passe oublié : demande dans l'app ; le lien de l'e-mail s'ouvre dans Safari, sans changement côté serveur.
- Jeton dans le **trousseau**, rattaché à son serveur. Changer de serveur demande de se déconnecter.

## 4. Choix techniques

| Domaine | Proposition |
|---|---|
| Interface | **SwiftUI** ; UIKit seulement pour la vue de carte |
| Carte | **MapKit** (`MKMapView`), fonds OSM, OpenTopoMap, Esri et « Randonnée » (question 1) |
| Profil | **Swift Charts** |
| Réseau | `URLSession`, `async/await`, modèles `Codable` |
| Stockage | Trousseau (jeton), fichiers (copies hors ligne, tuiles, photos, file d'attente ; SwiftData écarté au lot 7) |
| Position | Core Location |
| Photos | Sélecteur du système et appareil photo ; HEIC converti en JPEG et réduit avant l'envoi |
| Langues | Français et anglais, catalogue de textes Xcode ; langue de l'iPhone, modifiable dans l'app |
| Dépendances | **Aucune** |
| Tests | Swift Testing pour la logique, tests d'interface pour les parcours principaux |

### Organisation du code

```
Traceo-IOS/
  docs/                    plan et choix propres à l'app
  TraceoKit/               paquet Swift local, sans interface, testé seul
    API/                   client HTTP, modèles, erreurs
    Track/                 trace, historique, étapes, statistiques, position
    Offline/               zone, tuiles, file d'attente
    GPX/                   export hors ligne
    VectorTiles/           lecture et dessin du fond « Randonnée »
  Traceo-IOS/              application (écrans par fonctionnalité)
```

### Même résultat que le web

Les cas des tests `node:test` du web (trace, statistiques, suivi, hors ligne, GPX) sont repris en Swift, avec les mêmes entrées et les mêmes résultats attendus. Une randonnée doit afficher les mêmes km et le même D+ dans les deux applications.

## 5. Ce que le natif apporte

| Limite de la PWA | Dans l'app |
|---|---|
| Stockage que le navigateur peut vider | Fichiers conservés par l'app |
| HEIC non accepté | Conversion automatique |
| Import GPX par un bouton seulement | Aussi depuis Fichiers, Mail ou une autre app (« Ouvrir avec Traceo ») |
| Position arrêtée écran éteint | Possible en arrière-plan (v2) |

Les règles restent celles du web : limites d'OpenFreeMap (3 000 tuiles et 50 Mo par téléchargement, 4 requêtes à la fois), position jamais envoyée au serveur, attribution toujours visible.

## 6. Lots

Chaque lot se termine par une version utilisable, testée sur simulateurs iPhone et iPad.

### Version 1 : parité avec le web

| Lot | Contenu | C'est fini quand |
|---|---|---|
| **0. Socle et essai de carte** | Projet, identifiant, `TraceoKit`, icône, couleurs, textes FR / EN. **Essai du fond « Randonnée » dessiné en Swift** | Une tuile OpenFreeMap est lisible et fluide du zoom 7 au zoom 19 : on confirme ou on change la question 1 |
| **1. Connexion et navigation** | Choix du serveur, connexion, inscription, mot de passe oublié, session, onglets, Mon compte de base | On se connecte à `traceo.vanko.be`, on relance l'app sans se reconnecter |
| **2. Carte en lecture** | Fonds, position, recherche de lieu, traces et points de la zone, regroupement, « Sur la carte » et filtres | Même contenu que le web au même endroit |
| **3. Randonnée en lecture** | Fiche, étapes, profil lié à la carte, Mes enregistrements, export GPX | Mêmes chiffres que le web |
| **4. Édition de trace** | Points, sentiers / ligne droite / saut, déplacer, insérer, annuler, boucler, inverser, étapes, enregistrement automatique, création, import GPX | Une randonnée de 3 jours créée au doigt, puis relue sur le web |
| **5. Bivouacs et POI** | Fiche, création, photos, règle des 50 m, attente avant publication, demandes à l'administrateur | Cycle complet sur un serveur local |
| **6. Communauté** | Recherche, publication, fiches publiques, favoris, avis, profils, partage | Critères de la phase B, avec deux comptes |
| **7. Terrain** | Suivre une randonnée, km parcourus et restants, sens de marche, hors ligne, points créés sans réseau, GPX hors ligne | Critères de la phase C1 en **mode avion, sur un vrai iPhone** |
| **8. Finitions** | Export et suppression du compte, aides, accessibilité (VoiceOver, grands textes), mode sombre, clavier iPad, confidentialité | Recette complète sur iPhone et iPad |
| **9. Administration** | Demandes, avis, utilisateurs, contenus, journal, paramètres | Mêmes actions que le web (question 2) |

### Résultat de l'essai de carte (lot 0, 24/12/2026)

- **Lisibilité : bonne** sur des planches de 9 tuiles dessinées sur le Mac par le code de l'app (`TraceoKit`), à partir des vraies tuiles d'OpenFreeMap, autour de Chamonix et à Bruxelles : noms entiers d'une tuile à l'autre, sentiers, sommets avec altitude.
- **Vitesse sur le Mac** : environ 10 à 50 ms par tuile en triple définition, données déjà en mémoire. Ce n'est pas une mesure d'iPhone.
- **Dans l'app, simulateur iPhone 18 Pro (iOS 27.3)** : lisible et net aux zooms 7, 9, 11, 13 à 19 essayés, 60 images par seconde pendant le défilement et le pincement. En défilant vite, une zone nouvelle reste vide environ 0,5 s, le temps de charger ses tuiles.
- **Piège de MapKit** : les tuiles livrées avant la fin de son premier rendu sont perdues, et la carte garde des trous. Le fond n'est donc ajouté qu'à cet événement (`mapViewDidFinishRenderingMap`) : aucun trou sur 8 lancements, contre des trous à chacun des 5 lancements au zoom 14 sans cette attente. La carte d'Apple peut apparaître environ 0,2 s à l'ouverture.
- **Écarté** : dessiner nous-mêmes avec `MKOverlayRenderer`. MapKit n'y donne qu'un pixel par point, donc une carte floue.
- **Simulateur iPad Pro 11 pouces (iOS 27.0)** : aucun trou sur 8 lancements, rotation correcte. Après un pincement, les noms tombaient à la moitié de leur taille : MapKit prend toujours le niveau de tuile supérieur et le réduit. Corrigé en dessinant chaque tuile pour 180 points au lieu de 256 : les noms restent entre 71 et 142 % de la taille voulue.
- **Reste à vérifier** : vrai iPhone (vitesse, mémoire, batterie), démarrage sans réseau.
- iOS 26 est le minimum déclaré, mais aucun simulateur iOS 26 n'est installé : seules les versions 27 peuvent être essayées ici.

### Résultat du lot 1 (24/12/2026)

Essayé sur simulateurs iPhone 18 Pro et iPad Pro 11 pouces, avec un serveur Traceo local et jetable :

- **Vérifié** : changement de serveur, inscription, mauvais mot de passe, connexion, mot de passe oublié (e-mail reçu), relance sans se reconnecter, adresse vérifiée prise en compte, déconnexion, onglets, Mon compte, écran de connexion en anglais.
- **Serveur arrêté** : l'app garde la session et propose de réessayer. **Jeton refusé** (`401`) : retour à la connexion avec un message. Depuis le lot 7, l'app s'ouvre aussi sans réseau.
- L'adresse du fond « Randonnée » vient maintenant de `GET /api/map`.
- **Écart avec le web** : la langue se choisit dans les Réglages iOS de l'app, pas dans l'app.
- « Enregistrements » et « Rechercher » affichent « Bientôt disponible » jusqu'aux lots 3 et 6.
- **Reste à vérifier** : connexion à `traceo.vanko.be` avec un vrai compte, blocage après 5 échecs (message testé seulement au niveau de l'API).

### Résultat du lot 2 (24/12/2026)

Essayé sur simulateurs iPhone 18 Pro et iPad Pro 11 pouces, avec un serveur Traceo local et jetable et des données d'essai :

- **Vérifié** : les quatre fonds et leurs attributions, icônes et groupes communs, éventail, zoom sur un groupe de plus de 10, traces à partir du zoom 12 (départ, arrivée, boucle, saut en pointillé sur la trace choisie), choix depuis la carte et depuis la liste, filtres (dont un minimum supérieur au maximum), position accordée puis refusée, recherche de lieu (liste, résultat unique, aucun, limite atteinte ; réponses simulées), vue, fond et filtres gardés à la relance, anglais, iPad en portrait et en paysage.
- **Contenu privé d'un autre compte** : absent de la carte et de la liste.
- **Serveur arrêté** : la carte garde ses points, la liste prévient et propose de réessayer.
- **Fonds en images** (OSM, OpenTopoMap, Esri) : tuiles affichées sur 360 points au lieu de 256, pour que les noms restent lisibles. En échange, la carte montre un peu moins de détails au même zoom et l'image est un peu moins nette. Au-delà du dernier zoom servi, la tuile est agrandie.
- **Écarts avec le web** : ni bouton de zoom ni plein écran (pincement, carte déjà en plein écran) ; toucher une randonnée ou un point montre un résumé, les fiches arrivent aux lots 3 et 5 ; le bouton « + » arrive aux lots 4 et 5.
- **Pas de `NavigationStack` dans un panneau posé sur la carte de l'iPad** : elle fait remonter l'écran sous la barre d'onglets.
- **Reste à vérifier** : comparaison côte à côte avec le web sur `traceo.vanko.be`, vraie recherche de lieu, vrai iPhone (GPS, fluidité).

### Résultat du lot 3 (24/12/2026)

Essayé sur simulateurs iPhone 18 Pro et iPad Pro 11 pouces, avec un serveur Traceo local et jetable et des données d'essai :

- **Mêmes chiffres que le web** : une randonnée de référence (saut, altitudes manquantes, étapes) est calculée par le code JavaScript du web ; le code Swift doit retrouver chaque distance, altitude et statistique, étape par étape. Ce test est rejoué avec les autres. Rayon terrestre et arrondis repris du web.
- **Vérifié** : fiche à trois hauteurs sur iPhone, panneau latéral sur iPad et iPhone en paysage, rotation dans les deux sens, profil → trace et trace → profil, étape mise en évidence sur la carte et le profil, randonnées publiques d'un autre avec leur bivouac pas encore public, export GPX d'une randonnée entière jusqu'à la feuille de partage (fichier valide, une trace par jour), « Mes enregistrements » (trois listes, en deux colonnes avec aperçu sur iPad), serveur arrêté puis « Réessayer », anglais.
- **Écarts avec le web** : l'export est aussi proposé sur la fiche de ses propres randonnées ; une randonnée ouverte prend la place de « Sur la carte » sur iPad.
- **Favoris** : la liste se lit dès ce lot ; l'étoile pour en ajouter ou en retirer est arrivée au lot 6. L'onglet « Hors ligne » est arrivé au lot 7.
- **Reste à vérifier** : exports ZIP, en une seule trace et d'une étape seule, pas essayés à l'écran, tri et filtre des listes, randonnée réelle très longue, `traceo.vanko.be`, vrai iPhone.
- **Corrigé au lot 8** : sur iPad en portrait, le fond gris de la liste s'arrêtait sous la barre d'onglets.

### Résultat du lot 4 (24/12/2026)

Essayé sur simulateurs iPhone 18 Pro et iPad Pro 11 pouces, avec un serveur Traceo local et jetable. **Les sentiers venaient d'un BRouter simulé** : le vrai calcul d'itinéraire n'a pas été appelé.

- **Critère atteint, avec cette réserve** : une randonnée de trois jours créée au doigt sur l'iPhone (sentiers, ligne droite, saut, deux bivouacs, une fin d'étape) se relit dans l'application web avec le même tracé, les mêmes étapes et les mêmes chiffres.
- **Mêmes règles que le web** : 248 modifications au hasard sont jouées par le code JavaScript du web ; le code Swift doit donner la même trace à chaque fois. Ce test est rejoué avec les autres.
- **Gestes** : toucher la carte ajoute un point, glisser un point le déplace, toucher un point ou un segment ouvre son menu, appui long sur un segment y insère un point. Un réticule permet de viser au centre de la carte.
- **Vérifié** : annuler, inverser, boucler, « aucun chemin » (pointillés rouges), étapes (renommer, note, supprimer), titre, suppression d'une randonnée, import GPX (deux traces, fichier invalide, étape ajoutée, « Ouvrir avec Traceo » depuis Fichiers), calcul en panne puis « Recalculer », serveur arrêté puis enregistrement à son retour, app quittée juste après un geste, iPad en portrait et en paysage, anglais.
- **Choix faits** : modifier le titre et la description et supprimer une randonnée sont inclus dans ce lot ; pendant l'édition, le double toucher ne zoome pas (sinon chaque point posé attendrait) et la barre d'onglets est masquée. Publier est arrivé au lot 6.
- **Limite connue** : si l'app est fermée de force avant le retour du serveur, la dernière modification est perdue, comme sur le web. Réglé au lot 8.
- **Reste à vérifier** : vrai BRouter et `traceo.vanko.be`, gestes sur un vrai iPhone, « Rétablir » et le refus de déplacer un bivouac partagé à l'écran, trace proche de la limite de 500 points.

### Résultat du lot 5 (24/12/2026)

Essayé sur simulateurs iPhone 18 Pro et iPad Pro 11 pouces, avec un serveur Traceo local et jetable, deux comptes et l'administrateur. **BRouter était simulé**, donc les altitudes calculées aussi.

- **Critère atteint** : un bivouac est créé, reçoit une photo, est déplacé, modifié puis supprimé depuis l'app. Un point communautaire reçoit les quatre sortes de demandes ; déplacement et retrait de photo ont été acceptés, la suppression refusée, et l'app montre le résultat.
- **Créer** : **+** sur la carte ou dans « Enregistrements », la croix au centre désigne l'endroit, puis le formulaire. Revenir à la croix ne perd pas la saisie.
- **Règle des 50 m** : le point gênant est nommé, sauf s'il est encore caché, et la carte reste sur l'endroit visé.
- **Photos** : réduites à 2 048 pixels et débarrassées de leurs métadonnées, position comprise, **sur l'appareil** avant l'envoi.
- **Vérifié aussi** : trois photos au plus, fiche longue, conversion d'un point de la trace en bivouac, randonnée recalculée après le déplacement de son bivouac, serveur qui ne répond pas, rotation de l'iPad pendant un placement, anglais.
- **Écarts avec le web** : le crayon ouvre un menu au lieu d'un mode de modification ; un déplacement se fait à la croix, pas en glissant le marqueur ; une photo se supprime depuis son affichage en grand ; le commentaire d'une proposition est dans le même formulaire.
- **Arrivés ensuite** : favoris, avis, partage et profils au lot 6, création sans réseau au lot 7, traitement des demandes par l'administrateur au lot 9.
- **Reste à vérifier** : appareil photo (absent du simulateur), vrai BRouter, `traceo.vanko.be`, vrai iPhone.

### Résultat du lot 6 (24/12/2026)

Essayé sur simulateurs iPhone 18 Pro et iPad Pro 11 pouces (portrait et paysage), avec un serveur Traceo local et jetable, deux comptes connectés en même temps et le rôle d'administrateur. Le délai de 24 h avant qu'un point devienne communautaire a été avancé dans la base d'essai.

- **Critères de la phase B atteints** : une randonnée publiée et des bivouacs partagés se retrouvent par la carte et par texte depuis l'autre compte ; un favori se retrouve dans « Enregistrements », sans pouvoir être modifié ; un avis se donne, se modifie et se supprime.
- **Recherche** : onglet « Rechercher », sur deux colonnes sur iPad, avec aperçu. Texte sans tenir compte des accents, filtres, zone visible de la carte.
- **Publication** : depuis la fiche ou « Enregistrements ». Description et trace obligatoires. Rendue privée, la randonnée quitte la recherche et les favoris des autres ; republiée, elle y revient avec ses avis.
- **Administrateur** : il rend privée la randonnée d'un autre sans pouvoir la republier, et supprime un avis sans pouvoir le réécrire.
- **Vérifié aussi** : pages suivantes (résultats, avis, profil), auteur supprimé, randonnée devenue privée pendant qu'un autre la regarde, filtres invalides, anglais.
- **Corrigés en passant** : la carte se centrait au mauvais endroit si une fiche s'ouvrait pendant un long déplacement ; sur iPad, tourner l'écran depuis un autre onglet après une saisie laissait un vide en bas de la carte.
- **Écart avec le web** : une ligne de recherche ou de profil montre la sorte, l'altitude et la note d'un point, pas le pseudo de son créateur, que le serveur ne donne que dans la fiche.
- **Limite connue** : un lien partagé s'ouvre dans Safari, pas dans l'app (section 8, point 2).
- **Reste à vérifier** : `traceo.vanko.be`, vrai iPhone.

### Résultat du lot 7 (24/12/2026)

Essayé sur simulateurs iPhone 18 Pro (français) et iPad Pro 11 pouces (anglais, portrait et paysage), avec un serveur Traceo local et jetable. « Sans réseau » veut dire serveur et tuiles arrêtés, cache vidé. **Le critère du lot, le mode avion sur un vrai iPhone, reste à vérifier.**

- **Suivre une randonnée** : part parcourue, km faits et restants, place sur le profil, sens de marche, « Loin de la trace » avec une ligne vers le point le plus proche. L'écran se réduit au suivi : ni onglets, ni édition, ni avis. Le suivi reprend au lancement. La position n'est ni envoyée ni enregistrée.
- **Modifier un point en suivi** (demandes de Gregory, 25/12/2026) : la fiche d'un bivouac ou d'un POI garde son crayon, avec ou sans réseau, qu'il soit à moi ou à un autre. Déjà partagé, le changement est une demande à l'administrateur, comme hors suivi. Seul le point d'un autre pas encore partagé n'a pas de crayon (sauf bivouac repris dans ma randonnée) : le serveur refuserait. Un bivouac de la trace suivie se modifie, mais ne se déplace ni ne se supprime directement : la trace changerait en chemin. La copie hors ligne garde les changements. Écart avec le web, qui réserve le crayon aux points pas encore partagés.
- **Fiches modifiées sans réseau** (demande de Gregory, 25/12/2026) : les informations d'un point du serveur, à moi ou à un autre, se modifient aussi hors ligne, en suivi (ni déplacement, ni suppression, ni photo). Gardées sur l'appareil (`PendingEdits`), signalées par la flèche, elles partent au retour du réseau ou au lancement suivant : seuls les champs changés sont envoyés, et un point devenu public donne une demande à l'administrateur. Refusée, la modification reste avec son motif : « Réessayer » ou « Annuler la modification ». Un point créé hors ligne et pas encore envoyé se modifie en entier, sauf ses photos. Écart avec le web, qui ne modifie pas hors ligne un point déjà envoyé.
- **Hors ligne** : avant de suivre, l'app propose d'enregistrer la randonnée (carte de la zone, trace, étapes, bivouacs, POI, photos en option), puis contrôle les fichiers. Onglet « Hors ligne » dans « Enregistrements » : état, taille, mise à jour, retrait.
- **Sans réseau au lancement** : reprise du suivi en cours, sinon ouverture sur les randonnées enregistrées.
- **Points créés sans réseau** : gardés sur l'appareil, marqués d'une flèche, envoyés au retour du réseau, sans doublon. Refusé (moins de 50 m d'un autre) : « ! » et explication, on le déplace puis il repart.
- **GPX sans réseau** : fabriqué sur l'appareil, XML valide.
- **Randonnée d'un autre devenue privée** : effacée de l'appareil et annoncée ; si elle est suivie, à la fermeture seulement.
- **Déconnexion** : annonce ce qui sera perdu, puis efface les copies et la file d'attente.
- **Écart avec le plan** : des fichiers simples à la place de SwiftData. Une copie est un dossier, gardé ou effacé en entier, sans base à faire évoluer.
- **Écart avec le web** : l'onglet « Bivouacs et POI » s'appelle « Points », faute de place avec quatre onglets.
- **Corrigés en passant** : la carte reculait un peu à chaque lancement ; elle restait vide au lancement sans réseau tant qu'on ne la bougeait pas ; sur iPad, la barre latérale restait affichée pendant le suivi.
- **Limite connue** : la position n'est suivie que lorsque l'app est à l'écran, comme sur le web.
- **Reste à vérifier** : mode avion, GPS et batterie sur un vrai iPhone ; `traceo.vanko.be`.

### Résultat du lot 8 (24/12/2026)

Essayé sur les mêmes simulateurs et le même serveur local.

- **Aides** : carte, création d'une randonnée, création d'un point. Chacune s'ouvre une fois par compte, puis se retrouve dans « Compte › Aide ».
- **Mes données** : export du compte (archive ZIP, feuille de partage) et suppression du compte, avec ce qui part, ce qui reste, et le pseudo à retaper.
- **Trace non enregistrée** : une modification faite sans serveur survit à la fermeture forcée de l'app. Un message l'annonce au lancement ; ouvrir la randonnée la reprend et l'envoie. « Annuler » revient à la trace du serveur.
- **Mode sombre** : écrans, feuilles et formulaires. Les commandes posées sur la carte restent claires, comme les fonds de carte.
- **Grands caractères** : essayés à la taille d'accessibilité « L ». Sur la carte, les commandes cessent de grandir au-delà d'une certaine taille, sinon elles la cachent.
- **Clavier** : ⌘N, ⌘1 à ⌘3, ⌘F, ⌘L, Échap et Entrée au placement d'un point.
- **Confidentialité** : manifeste `PrivacyInfo.xcprivacy` ; message quand les conditions ou la politique de confidentialité changent.
- **Reste à vérifier** : VoiceOver à l'oreille (les libellés ont été contrôlés dans l'arbre d'accessibilité), raccourcis avec un vrai clavier d'iPad, vrai iPhone, `traceo.vanko.be`.

### Résultat du lot 9 (24/12/2026)

Essayé sur simulateurs iPhone 18 Pro (français) et iPad Pro 11 pouces (anglais, portrait), en mode sombre, avec un serveur Traceo local et jetable.

- **Accès** : entrée « Administration » de l'onglet Compte, pour l'administrateur seulement ; le nombre de demandes en attente est sur l'onglet et dans la liste.
- **Demandes** : modification acceptée (valeurs actuelle et proposée), déplacement accepté (petite carte et distance), suppression acceptée après confirmation, retrait de photo refusé.
- **Avis** : liste, avis « caché » d'une randonnée redevenue privée, ouverture sur la carte, suppression.
- **Utilisateurs** : chiffres du compte sans son adresse e-mail, accès à ses logs et à son profil, suppression après le détail de ce qui part.
- **Randonnées, bivouacs et POI** : recherche, ouverture sur la carte, renommer, rendre privée, exporter, supprimer. Un bivouac supprimé devient aussitôt une fin d'étape dans la randonnée ouverte.
- **Logs** : détail, logs plus anciens, filtres par type, utilisateur, adresse IP et dates.
- **Paramètres** : enregistrés dès qu'ils changent ; une valeur refusée remet l'ancienne, une réduction demande confirmation. Depuis le 26/12/2026 (demande de Gregory), la valeur est dans un cadre à droite du nom, le résultat s'affiche sous le réglage, et la valeur par défaut n'apparaît que si le réglage en diffère, avec un bouton pour la rétablir.
- **Non essayé à la main** : export GPX depuis l'administration (même feuille que pour ses propres randonnées), acceptation d'un retrait de photo, chargement des logs plus anciens, message d'une demande déjà traitée ailleurs, grands caractères sur ces pages, `traceo.vanko.be`.

Le lot 4 est le plus gros, le lot 0 le plus incertain. Le lot 7 dépend directement du résultat du lot 0.

### Version 2 : propre à iOS, hors de ce plan

Les specs web réservent ces fonctions à l'app iOS, mais elles ne sont **pas spécifiées** : enregistrement du parcours, alerte de sortie de trace, guidage. S'y ajouteraient une activité en direct sur l'écran verrouillé et l'Apple Watch. Il faudra une spec avant de les construire.

## 7. Risques

| Risque | Réponse |
|---|---|
| MapKit n'affiche pas de tuiles vectorielles : il faut les décoder et les dessiner, noms de lieux compris | Essai dès le lot 0, avec une solution de repli (question 1) |
| L'édition au doigt entre en conflit avec le déplacement de la carte | Mode « édition » séparé, comme sur le web ; essais sur appareil dès le lot 4 |
| La logique Swift s'écarte peu à peu de celle du web | Cas de test communs, repris à chaque changement du web |
| Un même compte modifie une randonnée sur deux appareils | Règle actuelle : le dernier enregistrement gagne |
| OSM, OpenTopoMap et Esri peuvent bloquer l'app | App identifiée dans ses requêtes ; risque déjà accepté pour le web |

## 8. Besoins côté serveur Traceo (signalés, pas faits)

Aucun n'empêche de commencer.

1. **Textes juridiques** : les CGU et la politique de confidentialité parlent du navigateur ; il faudra y décrire l'app avant une diffusion publique.
2. **Liens de partage** : pour ouvrir l'app au lieu de Safari, le serveur doit publier un fichier `apple-app-site-association`, absent aujourd'hui.
3. **Signalements** : reportés dans les specs web (`avis.md`), mais demandés par l'App Store (question 4).

## 9. Questions

Sans réponse contraire, je prends la recommandation.

### 1. Moteur de carte

| Option | Pour | Contre |
|---|---|---|
| **A. MapKit et dessin du fond en Swift (recommandé)** | Respecte « uniquement en Swift », natif, aucune dépendance | Dessin des tuiles à écrire ; rendu des noms incertain jusqu'à l'essai |
| B. MapLibre Native | Fait pour les tuiles vectorielles et le hors ligne | Bibliothèque externe en C++, contraire à la demande |
| C. MapKit, sans fond hors ligne | Le plus rapide | Perd la carte sans réseau, l'intérêt principal sur le terrain |

Je recommande A, et B seulement si l'essai du lot 0 échoue et avec ton accord.

### 2. Administration dans l'app

- **A. En dernier lot (recommandé)** : l'administrateur garde le web d'ici là.
- B. Seulement les demandes et les avis, utiles en déplacement.
- C. Jamais : web uniquement.

### 3. Version minimale d'iOS

- **A. iOS 26 (recommandé)** : première version avec la nouvelle barre d'onglets, plus d'appareils compatibles.
- B. iOS 27.3, réglage actuel du projet : plus simple, mais exclut tout appareil pas à jour.

### 4. Diffusion

- **A. Tes appareils et TestFlight d'abord (recommandé)** : on décide de l'App Store après le lot 8.
- B. App Store dès la version 1 : il faut prévoir en plus de quoi **signaler un contenu et bloquer un utilisateur**, donc des changements côté serveur (règle 1.2 d'Apple sur les contenus d'utilisateurs).

### 5. Accès sans compte

Le web permet de tout consulter sans compte. Ta demande ne prévoit que la connexion.

- **A. Pas d'accès visiteur (recommandé)** : conforme à ta demande.
- B. Un lien discret « Continuer sans compte ». À envisager pour l'App Store : la règle 5.1.1(v) demande un accès sans connexion quand l'app n'a pas de fonctions importantes liées au compte. Traceo en a, mais Apple peut discuter la partie consultation.

### 6. Barre d'onglets sur iPad

- **A. Placement du système (recommandé)** : en haut, transformable en barre latérale.
- B. Forcée en bas comme sur iPhone : identique partout, mais contraire à l'usage de l'iPad.

### 7. Identifiant de l'application

Proposition : **`be.vanko.traceo`**. Difficile à changer une fois l'app diffusée.
