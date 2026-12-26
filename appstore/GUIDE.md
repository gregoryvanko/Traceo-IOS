# Publier Traceo sur l'App Store

Guide préparé le 26/12/2026 pour la version 1.0 (`be.vanko.traceo`). Il suit l'ordre d'App Store Connect. Les blocs en anglais sont à coller tels quels ; les valeurs entre `[crochets]` sont à compléter par vous.

## 0. À régler avant d'envoyer l'app à Apple

| # | Point | Pourquoi | Gravité |
|---|---|---|---|
| 1 | **Signaler un contenu et bloquer un utilisateur** : absents de l'app et du serveur | Règle 1.2 : toute app avec du contenu d'utilisateurs doit avoir un filtrage, un signalement suivi d'une réponse rapide, un blocage et un contact publié. Traceo n'a que le contact et la suppression par l'administrateur | **Refus très probable** |
| 2 | **Compte de démonstration** sur `traceo.vanko.be`, avec du contenu | Règle 2.1 : Apple doit pouvoir tout essayer. La recherche publique du serveur ne renvoie aujourd'hui aucune randonnée | **Refus très probable** |
| 3 | **Compte obligatoire dès l'ouverture** | Règle 5.1.1(v) : ce qui ne dépend pas d'un compte devrait être accessible sans connexion. Le site permet la consultation sans compte, pas l'app | Risque réel |
| 4 | **Conditions des fonds de carte** : OpenStreetMap (fond par défaut), OpenTopoMap, Esri | Serveurs gratuits ou sous licence, qui peuvent limiter ou refuser une app publique. À vérifier chez chacun, surtout Esri. Vous déclarez à Apple avoir ces droits (étape 2) | Risque réel |
| 5 | **Textes juridiques** | Les CGU parlent d'une « web application » et la politique du « browser », jamais de l'app iPhone et iPad | À corriger |
| 6 | **Manifeste de confidentialité** : « Search History » ajouté le 26/12/2026 | Il dit maintenant la même chose que l'étape 5 | Fait |
| 7 | **Essai sur un vrai iPhone** : mode avion, appareil photo, GPS, vrai serveur | Noté comme restant à faire dans `docs/plan-ios.md`. iOS 26, la version minimale déclarée, n'a pas été essayé non plus | Fortement conseillé |

En attendant, **TestFlight en test interne** ne demande pas de validation par Apple : c'est le bon moyen de faire le point 7.

## 1. Créer l'app

*Apps → + → New App*

| Champ | Réponse |
|---|---|
| Platforms | iOS |
| Name | `Traceo` |
| Primary Language | English (U.S.) |
| Bundle ID | `be.vanko.traceo` (n'apparaît que s'il est enregistré sur le compte développeur) |
| SKU | `traceo-ios` (interne, jamais affiché) |
| User Access | Full Access |

Je n'ai pas vérifié si le nom est libre : App Store Connect le dira à la création. Noms de secours : `Traceo: Hike & Bivouac` ou `Traceo Hiking Planner`.

## 2. App Information

**Subtitle** (30 caractères au plus)

```text subtitle
Multi-day hikes and bivouacs
```

| Champ | Réponse |
|---|---|
| Primary Category | Sports (comme dans le projet Xcode) |
| Secondary Category | Navigation |
| License Agreement | Apple's Standard License Agreement |

### Content Rights

> Does your app contain, show, or access third-party content?

**Yes**, et confirmez que vous avez les droits nécessaires, **après** avoir réglé le point 4 de l'étape 0. Contenus concernés : cartes OpenStreetMap, OpenTopoMap, Esri, OpenFreeMap / OpenMapTiles, et contenus des utilisateurs.

## 3. Age Rating

Les intitulés peuvent varier légèrement à l'écran.

| Section | Question | Réponse |
|---|---|---|
| In-App Controls | Parental Controls | No |
| | Age Assurance | No |
| Capabilities | Unrestricted Web Access | No (les liens s'ouvrent dans Safari) |
| | **User-Generated Content** | **Yes** (randonnées, bivouacs, photos, avis publics) |
| | Social Media | No, voir ci-dessous |
| | Messaging and Chat | No |
| | Shared Location | No (la position n'est jamais envoyée à d'autres) |
| | Advertising | No |
| Mature Themes | Profanity, Horror, Alcohol / Tobacco / Drugs, Dating | None / No |
| Medical or Wellness | Medical Information, Health or Wellness Topics | None / No |
| Sexuality or Nudity | Toutes | None |
| Violence | Toutes, armes comprises | None |
| Chance-Based Activities | Gambling, Simulated Gambling, Contests, Loot Boxes | None / No |

**Social Media est une appréciation.** Apple vise les apps où l'on rediffuse, amplifie ou commente des contenus dans un fil ou « une méthode de découverte similaire ». Traceo n'a ni fil, ni abonnement, ni partage interne, mais il a une recherche publique, des avis et des profils. « No » me paraît défendable. « Yes » est la réponse prudente et fait passer l'app à 13+.

Résultat attendu avec ces réponses : **4+**.

## 4. Pricing, disponibilité et Europe

| Écran | Réponse |
|---|---|
| Price | Free (0.00) |
| In-App Purchases / Subscriptions | Aucun |
| Availability | Tous les pays, ou d'abord la Belgique, la France, le Luxembourg et l'Espagne : ce sont les régions minimales prévues pour le calcul des sentiers. Ailleurs, le tracé automatique peut ne pas marcher |
| iPhone and iPad Apps on Apple Silicon Macs | Décocher : jamais essayé |
| Apple Vision Pro | Décocher : jamais essayé |

### Digital Services Act (Business → Compliance)

Déclaration obligatoire pour l'Union européenne. Pour une app gratuite, sans publicité, éditée à titre personnel et sans activité commerciale : **« This is not a trader account »**. C'est à vous d'en juger, pas à moi : si vous l'éditez dans le cadre d'une activité professionnelle, vous êtes « trader », et votre adresse, votre téléphone et votre e-mail seront affichés.

## 5. App Privacy

**Privacy Policy URL**

```text url
https://traceo.vanko.be/legal/privacy.en.html
```

> Do you or your third-party partners collect data from this app?

**Yes, we collect data from this app.**

Cochez ces six types. Pour chacun : usage **App Functionality** seulement, **Linked to the user: Yes**, **Used for tracking: No**.

| Type | Ce que c'est dans Traceo |
|---|---|
| Contact Info → Email Address | Adresse du compte |
| Identifiers → User ID | Pseudo et identifiant du compte |
| User Content → Photos or Videos | Photos des bivouacs et POI |
| User Content → Other User Content | Randonnées, points, avis |
| Search History → Search History | Texte cherché, gardé dans les logs du serveur (90 jours aujourd'hui) |
| Usage Data → Product Interaction | Activités et appels enregistrés dans les logs |

**Location : ne pas cocher**, car le GPS reste sur l'appareil. Limite à connaître : quand on centre la carte sur soi, la zone affichée est demandée au serveur et reste dans ses logs. Si vous préférez la prudence maximale, déclarez aussi *Coarse Location*, avec les mêmes réponses.

## 6. Version 1.0 : textes de la fiche

**Promotional Text** (170 au plus, modifiable à tout moment)

```text promo
Plan hikes of several days, choose where to sleep, and keep the map on your device. On the trail, see how far you have walked and how far is left, even with no signal.
```

**Description** (4 000 au plus)

```text description
Traceo helps you prepare hikes of several days with bivouacs, then follow them on the ground, even without a network.

Tap the map and the track follows the trails. Split it into days, choose where each night is spent, and keep everything on your iPhone or iPad before you leave.

DRAW YOUR TRACK
• Link points along trails or in a straight line
• Move, insert or delete points, undo and redo, reverse the track or make it a loop
• Add a jump for a bus or a train: it does not count in the distance or the elevation gain
• Import a GPX file, or export your hike to GPX

PLAN DAY BY DAY
• End each stage at a bivouac or at a simple stop
• Give every stage a name and a note
• See the distance, the elevation gain and loss, and the elevation profile, for the whole hike and for each stage

KNOW THE GROUND
• Find bivouacs, water points, viewpoints and dangers on the map
• Check whether a bivouac has water, shelter or flat ground, and how many tents fit
• Choose between four base maps: standard, topographic, satellite and hiking

FOLLOW WITHOUT A NETWORK
• Save the map of the area, the track, the stages and the points on your device
• See your position on the track and on the profile, with the distance done and left
• Get an on-screen warning when you are far from the track
• Add a bivouac or a point of interest with no signal: it is sent when the network is back

SHARE, IF YOU WANT TO
• Your hikes stay private until you publish them
• Search public hikes, keep favourites and write reviews
• Bivouacs and points of interest are shared with the community after a short delay

YOUR DATA
• No ads and no tracking
• Your GPS position is neither sent to the Traceo server nor recorded
• Export all your data or delete your account from the app

GOOD TO KNOW
• A free account is required
• Requires iOS 26 or iPadOS 26
• Traceo shows your position only while the app is on screen. It gives no voice directions and does not record your walk
• Automatic tracks depend on the regions covered by the server
• Distances, elevations and tracks are estimates. Points added by the community are not verified. Always carry another means of finding your way, and check the local rules on wild camping

Map data © OpenStreetMap contributors.

Terms of use: https://traceo.vanko.be/legal/terms.en.html
```

**Keywords** (100 octets au plus ; ni « Traceo » ni les mots du sous-titre, déjà pris en compte)

```text keywords
trail,backpacking,gpx,trekking,offline map,camping,route planner,elevation,topo,thru-hike,trek
```

**Support URL** (cette page affiche votre adresse de contact, exigée par Apple)

```text url
https://traceo.vanko.be/legal/terms.en.html
```

**Marketing URL**

```text url
https://traceo.vanko.be
```

**Copyright** : `2026 [votre nom complet]` (Apple ajoute le ©).

**What's New** : pas demandé pour une première version.

## 7. Captures d'écran

Déposez les fichiers dans l'ordre de leur numéro.

| Emplacement | Dossier | Taille | Nombre |
|---|---|---|---|
| iPhone 6.9" | [iphone-6.9](screenshots/iphone-6.9/) | 1320 × 2868 | 7 |
| iPhone 6.3" | [iphone-6.3](screenshots/iphone-6.3/) | 1206 × 2622 | 7 |
| iPad 13" | [ipad-13](screenshots/ipad-13/) | 2064 × 2752 | 6 |

Les pages d'Apple ne disent pas toutes la même chose sur la taille d'iPhone obligatoire : les deux sont prêtes. Le jeu 6.3" est composé à partir des mêmes captures que le 6.9".

Les captures brutes, sans titre, sont dans [raw](screenshots/raw/), et [compose.py](screenshots/compose.py) refait les visuels si vous changez un titre. L'app, la carte et les sentiers sont réels ; les comptes, randonnées et avis visibles sont des **exemples inventés** sur un serveur local.

### En-tête et résultats de recherche

Dans *Informations de la page produit*, premier onglet. Ces images sont **facultatives** et n'apparaissent que sous iOS 27 / iPadOS 27 et suivants.

| Emplacement | Fichier | Taille |
|---|---|---|
| En-tête | [header-3840x1646.png](creative-assets/header-3840x1646.png) | 3840 × 1646 |
| Résultats de recherche | [search-results-3840x2560.png](creative-assets/search-results-3840x2560.png) | 3840 × 2560 |
| Les deux, à la place des précédentes | [universal-5244x2950.png](creative-assets/universal-5244x2950.png) | 5244 × 2950 |

- Chargez les deux premières ; l'image universelle n'est qu'une solution de rechange, une seule image par emplacement.
- Le dessin reprend l'icône (tente, montagnes, lune) et une trace avec ses étapes. Il ne contient **aucune phrase**, donc il sert pour toutes les langues, ni carte de tiers.
- Après le chargement, touchez **Aperçu** et contrôlez iPhone et iPad, en portrait et en paysage.
- **Résultats de recherche, au choix** : avec cette image, on voit une illustration ; sans elle, Apple montre vos captures, donc l'app elle-même.
- Le menu de langue, en haut à droite, indique la langue que vous remplissez. Les textes et captures de ce guide sont en anglais : choisissez **anglais** avant de les déposer.

[compose.py](creative-assets/compose.py) refait les trois images.

## 8. Build

1. Dans Xcode, vérifiez l'équipe dans *Signing & Capabilities*, puis choisissez *Any iOS Device*.
2. *Product → Archive*, puis *Distribute App → App Store Connect*.
3. Le numéro de build doit dépasser le dernier envoyé. Le projet est à **1.0 (4)**, modification pas encore commitée.
4. Dans la version 1.0, section *Build*, choisissez-le.

### Export Compliance

> What type of encryption algorithms does your app implement?

**None of the algorithms mentioned above.** L'app n'utilise que le HTTPS et le trousseau fournis par iOS. La clé `ITSAppUsesNonExemptEncryption` est à `NO` dans `Info.plist` depuis le 26/12/2026 : la question ne devrait plus être posée pour les builds archivés ensuite.

## 9. App Review Information

| Champ | Réponse |
|---|---|
| Sign-in required | Coché |
| User name | `[pseudo du compte de démonstration]` |
| Password | `[son mot de passe]` : à saisir seulement dans App Store Connect, jamais dans ce dépôt |
| Contact | `[prénom, nom, téléphone au format +32…, e-mail]` |

**Compte de démonstration** à préparer sur `traceo.vanko.be` : un compte ordinaire (pas l'administrateur), une randonnée de plusieurs étapes avec un bivouac, et au moins une randonnée publique d'un **autre** compte, pour que la recherche, les avis et les favoris aient quelque chose à montrer. Attention : les bivouacs et POI créés deviennent publics après 1 heure.

**Notes** (4 000 octets au plus). Ne collez le paragraphe entre crochets qu'une fois le point 1 de l'étape 0 réalisé, et adaptez-le.

```text notes
Traceo plans hikes of several days with bivouacs and helps follow them without a network.

SIGNING IN
Please use the demo account above. Leave the "Server" field at its default value, traceo.vanko.be. An account is needed because hikes, bivouacs and favourites are stored with the user and shared between devices. There is no third-party sign-in and nothing to buy.

WHAT TO TRY
1. Tap the search tab, open a public hike, then show it on the map.
2. On the map, tap +, create a hike, then tap two points on trails in France or Belgium. The track follows the trails.
3. Open a hike and tap the walking figure. Choose "Save on the device", then "Follow this hike". This also works in airplane mode.
You are probably not near the track, so a "Far from the track" warning is expected. A simulated location on the track shows the distance done and left.

LOCATION
Location is used only while the app is on screen, to show the user on the map. It is not sent to our server.

CAMERA AND PHOTOS
Used only when the user adds a photo to a bivouac or a point of interest. Metadata, including location, is removed before upload.

ACCOUNT DELETION
Account tab, then "Delete my account".

[USER-GENERATED CONTENT
Every public hike, bivouac, review and photo has a "Report" action, and any user can be blocked from their profile. Reports are reviewed within 24 hours, and offending content and accounts are removed. Contact: info@traceo.vanko.be]
```

## 10. Envoyer

1. *Version Release* : **Manually release this version**, pour choisir le moment de la sortie.
2. *Add for Review*, puis *Submit for Review*.
3. Gardez le serveur en marche et le compte de démonstration intact pendant tout l'examen.

Les **étiquettes d'accessibilité** (*Accessibility*) sont facultatives pour l'instant. Ne les déclarez qu'après un essai complet avec chaque fonction, par exemple VoiceOver.

## Sources Apple

[Tailles des captures](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) · [Champs de la version](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/) · [Classification par âge](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/) · [Question « Social Media »](https://developer.apple.com/news/?id=tlur8uvi) · [Règles d'examen](https://developer.apple.com/app-store/review/guidelines/) · [Confidentialité](https://developer.apple.com/app-store/app-privacy-details/) · [Statut de trader](https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements/)
- [Creative assets specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications)
- [Asset best practices](https://developer.apple.com/app-store/asset-best-practices/)
