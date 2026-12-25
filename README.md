<p align="center">
  <img src="Traceo-IOS/Traceo-IOS/Assets.xcassets/Logo.imageset/logo.png" width="120" alt="Icône de Traceo">
</p>

# Traceo pour iPhone et iPad

Traceo sert à **préparer des randonnées de plusieurs jours avec bivouacs**, puis à **les suivre sur le terrain, même sans réseau**.

Ce dépôt contient l'application native, écrite en Swift. Elle se connecte à un serveur [Traceo](https://github.com/gregoryvanko/Traceo), le même que l'application web : vos randonnées, bivouacs et favoris se retrouvent des deux côtés.

- **Appareils** : iPhone et iPad, iOS et iPadOS 26 ou plus récent
- **Langues** : français et anglais
- **Compte** : nécessaire, à créer dans l'application
- **Serveur** : `traceo.vanko.be` par défaut, modifiable sur l'écran de connexion

## En bref

1. **Tracez** : touchez la carte, la trace suit les sentiers d'un point à l'autre.
2. **Découpez en jours** : choisissez où finit chaque étape, sous la tente ou ailleurs.
3. **Gardez la randonnée hors ligne** avant de partir.
4. **Suivez-la** : votre position sur la trace, les kilomètres parcourus et restants.

## Fonctionnalités

### Carte

- Quatre fonds : plan (OpenStreetMap), carte topographique (OpenTopoMap), vue satellite (Esri) et carte de randonnée, qui met les sentiers en avant et fonctionne hors ligne.
- Randonnées, bivouacs et points d'intérêt (POI) de la zone visible, avec une liste et des filtres.
- Recherche d'une ville, d'un sommet ou d'un refuge.
- Centrage sur votre position.

### Créer une randonnée

- Points reliés par les sentiers, en ligne droite, ou par un saut en transport, qui ne compte ni dans la distance ni dans le dénivelé.
- Points à déplacer, insérer ou supprimer ; annuler et rétablir ; inverser le sens ; boucler.
- Étapes avec un nom et une note, terminées par un bivouac ou une simple fin d'étape.
- Distance, dénivelé et profil altimétrique, pour la randonnée entière et pour chaque étape.
- Enregistrement automatique. Une modification faite sans serveur est gardée, puis envoyée quand vous rouvrez la randonnée.
- Import de fichiers GPX, aussi depuis Fichiers ou une autre application, et export en GPX.

### Bivouacs et points d'intérêt

- Bivouacs, points d'eau, points de vue et dangers, avec description, informations utiles et photos.
- Un nouveau point n'est d'abord visible que de vous. Après un délai fixé par le serveur, il est partagé avec la communauté.
- Une fois partagé, un point ne se modifie plus directement : chacun peut proposer un changement, que l'administrateur accepte ou refuse.
- Deux points du même type sont toujours à 50 m au moins l'un de l'autre, pour éviter les doublons.

### Sur le terrain

- Suivi d'une randonnée : position sur la trace et sur le profil, distance parcourue et restante, sens de marche, avertissement à l'écran si vous êtes loin de la trace.
- Hors ligne : carte de la zone, trace, étapes, bivouacs et POI gardés sur l'appareil, photos en option.
- Bivouacs et POI à créer, ou fiches à modifier, même sans réseau. Tout est envoyé au retour de la connexion.
- Export GPX fabriqué sur l'appareil, sans réseau.

> La position n'est suivie que lorsque l'application est à l'écran. Il n'y a ni guidage vocal, ni enregistrement du parcours, ni alerte de sortie de trace en arrière-plan.

### Communauté

- Publication de vos randonnées, privées tant que vous ne le décidez pas.
- Recherche des randonnées publiques, bivouacs et POI, par texte et par filtres.
- Favoris, avis avec note, profils publics.
- Partage par un lien, lisible dans un navigateur sans compte.

### Compte et administration

- Vos chiffres, votre profil public, l'export de toutes vos données et la suppression du compte.
- Aides intégrées : la carte, créer une randonnée, créer un point.
- Pour l'administrateur : demandes de changement, avis, utilisateurs, contenus, logs et paramètres du serveur.

### Sur iPad

La carte reste visible à côté des fiches, et les listes s'affichent sur deux colonnes. Raccourcis clavier :

| Raccourci | Action |
|---|---|
| ⌘N | Nouvelle randonnée |
| ⌘1, ⌘2, ⌘3 | Carte, Enregistrements, Compte |
| ⌘F | Rechercher |
| ⌘L | Ma position |

## Confidentialité

- Votre **position** n'est ni envoyée au serveur Traceo ni enregistrée.
- Les **photos** sont réduites et débarrassées de leurs métadonnées, position comprise, avant l'envoi.
- La **connexion** est gardée dans le trousseau de l'appareil. L'application refuse un serveur sans HTTPS, sauf une machine locale en développement.
- Les **fonds de carte** sont téléchargés directement chez leurs fournisseurs, qui voient donc quelles zones vous affichez.

## Développement

### Lancer l'application

Il faut un Mac avec **Xcode 27**. Le projet n'a aucune dépendance externe.

1. Ouvrez `Traceo-IOS/Traceo-IOS.xcodeproj`.
2. Choisissez le schéma `Traceo-IOS` et un simulateur, puis lancez avec ⌘R.
3. Sur un vrai appareil, choisissez d'abord votre équipe dans *Signing & Capabilities*.

Pour vos essais, préférez un serveur Traceo local : saisissez par exemple `localhost:3000` (avec le port de votre serveur) sur l'écran de connexion. Un bivouac ou un POI créé sur un serveur partagé devient public.

### Lancer les tests

La logique est dans un paquet Swift sans interface, testé directement sur le Mac :

```bash
swift test --package-path Traceo-IOS/TraceoKit
```

Une partie des tests compare les résultats à ceux du code de l'application web, pour que les deux donnent les mêmes traces et les mêmes chiffres.

### Organisation du code

| Dossier | Contenu |
|---|---|
| `Traceo-IOS/Traceo-IOS/` | L'application, en SwiftUI, un dossier par fonctionnalité |
| `Traceo-IOS/TraceoKit/` | La logique : API, trace, profil, suivi, hors ligne, dessin de la carte de randonnée |
| `docs/plan-ios.md` | Choix techniques, écarts avec le web, essais faits et restant à faire |

La carte utilise MapKit, le profil Swift Charts. Les règles fonctionnelles sont décrites dans le dossier `docs/` du [dépôt Traceo](https://github.com/gregoryvanko/Traceo).

## Limites connues

- Un lien partagé s'ouvre dans le navigateur, pas dans l'application.
- L'application a surtout été essayée sur simulateurs. Ce qui reste à vérifier sur un vrai appareil est noté dans [docs/plan-ios.md](docs/plan-ios.md).

## Sources des cartes

[OpenStreetMap](https://www.openstreetmap.org/copyright), [OpenTopoMap](https://opentopomap.org), [Esri](https://www.esri.com), [OpenFreeMap](https://openfreemap.org) et [OpenMapTiles](https://www.openmaptiles.org/). Leurs mentions complètes sont affichées sur la carte.
