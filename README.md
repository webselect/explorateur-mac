# Explorateur pour Mac

Un explorateur de fichiers pour macOS qui reprend l'ergonomie de l'**Explorateur de fichiers de Windows** : barre d'adresse cliquable, barre de commandes, volet « Accès rapide », vue Détails, et surtout le raccourci **Windows + E** (⌘E sur Mac) pour ouvrir une nouvelle fenêtre de n'importe où.

App native écrite en Swift / SwiftUI, aucune dépendance.

## Fonctionnalités

- **⌘E global** (= touche Windows + E sur un clavier PC) : ouvre une nouvelle fenêtre depuis n'importe quelle app. Chaque appui ouvre une fenêtre de plus.
- Barre d'adresse en « fil d'Ariane » ; cliquez dans la zone vide (ou ⌘L) pour taper un chemin (`~/Documents`, `/Applications`…). Taper `cmd` ou `terminal` ouvre un Terminal dans le dossier.
- Précédent / Suivant / Dossier parent / Actualiser.
- Barre de commandes : Nouveau (dossier, document texte), Couper, Copier, Coller, Renommer, Partager, Supprimer, Trier, Afficher.
- Volet latéral : Bureau, Téléchargements, Documents, Images, Musique, Vidéos, dossier perso, Applications + disques (« Ce Mac »).
- Bouton **⏏ Éjecter** à côté des disques externes. Quand plusieurs volumes sont sur le même disque physique (ex. deux partitions), ils sont reliés par une accolade à **un seul bouton** qui éjecte tout le disque. Une fenêtre ouverte sur un disque éjecté revient au dossier personnel.
- Vue **Détails** (colonnes triables : Nom, Modifié le, Type, Taille) et vue **Grandes icônes** avec miniatures.
- Recherche instantanée dans le dossier ; **Entrée** pour chercher aussi dans les sous-dossiers.
- Clic droit dans le vide (vue Détails ou Grandes icônes) : **Nouveau dossier**, **Nouveau fichier ▸** (document texte, Markdown, script shell exécutable, fichier vide), **Ouvrir dans le Terminal** (et dans Ghostty, iTerm, Warp… s'ils sont installés), Coller, Affichage, Trier, Propriétés. Le nouvel élément passe directement en renommage.
- Clic droit sur un élément : Ouvrir, Ouvrir avec…, Ouvrir dans une nouvelle fenêtre / un nouvel onglet, Couper/Copier/Coller, Compresser en ZIP, Copier le chemin, Renommer, Supprimer, Propriétés, Ouvrir dans le Terminal.
- Couper/Copier/Coller compatibles avec le Finder.
- Glisser-déposer entre fenêtres, sur un dossier, ou depuis/vers le Finder : même disque = **déplacer**, autre disque = **copier**. Tenir **⌥** force la copie, **⌘** force le déplacement (même en cours de glisser). Le curseur affiche ＋ pour une copie et une étiquette « Copier vers… / Déplacer vers… » suit la souris, comme sous Windows.
- **Avancement des copies** : pourcentage, temps restant et bouton Annuler dès qu'une copie ou un déplacement dure un peu.
- **Fichier déjà présent** : Remplacer, Renommer, Ignorer ou Annuler, avec « Faire de même » pour les suivants. Un élément remplacé va à la corbeille, il n'est jamais supprimé définitivement.
- **Accès rapide modifiable** (épingler, retirer, réordonner) et section **Stockage en ligne**.
- **Thèmes** (Affichage → Thème) : Automatique (macOS), **Aurore** (sombre, icônes au trait, volet à droite et commandes en bas) et **Sable** (clair, icônes papier, volet sur toute la hauteur). On peut en installer d'autres depuis la [galerie](https://explorateur.andreparent.com/themes) ou fabriquer le sien : voir [themes/](themes/README.md).
- **Raccourcis modifiables** (Explorateur → Raccourcis clavier…, ⌘,) : changer, ajouter ou retirer les raccourcis de chaque action, y compris le raccourci global.
- **Mises à jour en un clic** : l'app consulte GitHub au lancement puis une fois par jour ; une pastille discrète apparaît en bas des fenêtres, sans fenêtre qui surgit. Chaque mise à jour est signée (Ed25519) et vérifiée avant d'être installée.
- Onglets (⌘T), éléments masqués (⇧⌘.), actualisation automatique quand le dossier change.
- **20 langues** : français (langue d'origine), anglais, chinois simplifié, hindi, espagnol, arabe (interface inversée de droite à gauche), bengali, portugais (Brésil), russe, indonésien, ourdou, allemand, japonais, marathi, vietnamien, télougou, turc, tamoul, coréen et italien. L'app suit la langue du Mac ; on peut la forcer par app dans Réglages Système → Général → Langue et région → Applications.
- Reste dans la barre des menus quand toutes les fenêtres sont fermées, pour que ⌘E fonctionne toujours. Démarre automatiquement à l'ouverture de session (désactivable).

## Raccourcis

Raccourcis d'origine ; tous se changent dans Explorateur → Raccourcis clavier….

| Windows | Mac (cette app) | Action |
|---|---|---|
| Win + E | ⌘E | Nouvelle fenêtre (global) |
| Ctrl + N | ⌘N | Nouvelle fenêtre au même dossier |
| Ctrl + T | ⌘T | Nouvel onglet |
| Ctrl + Maj + N | ⇧⌘N | Nouveau dossier |
| Entrée | ↩ | Ouvrir |
| F2 | F2 | Renommer |
| Suppr | ⌦ ou ⌘⌫ | Placer dans la Corbeille |
| Alt + ← / → | ⌥← / ⌥→ (ou ⌘[ / ⌘]) | Précédent / Suivant |
| Retour arrière | ⌫ | Précédent |
| Alt + ↑ | ⌥↑ | Dossier parent |
| Ctrl + C / X / V | ⌘C / ⌘X / ⌘V | Copier / Couper / Coller |
| Ctrl + A | ⌘A | Tout sélectionner |
| Alt + Entrée | ⌘I | Propriétés |
| F5 | F5 ou ⌘R | Actualiser |
| Ctrl + F | ⌘F | Rechercher |
| Ctrl + L / Alt + D | ⌘L | Modifier l'adresse |
| — | ⌘Q | Fermer toutes les fenêtres (l'app reste active pour ⌘E) |
| — | ⌥⌘Q | Quitter complètement |

## Installation

**Télécharger :** [Explorateur.dmg](https://github.com/webselect/explorateur-mac/releases/latest/download/Explorateur.dmg) (macOS 14 ou plus récent, Mac Apple ou Intel). Ouvrez le fichier, glissez Explorateur dans Applications, puis ouvrez-le.

**Ou avec [Homebrew](https://brew.sh) :**

```bash
brew install --cask webselect/tap/explorateur
```

L'app n'est pas encore notarisée par Apple : au premier lancement, macOS refuse de l'ouvrir.
- **macOS 15 et plus récent :** cliquez sur « Terminé », puis allez dans Réglages Système → Confidentialité et sécurité, descendez jusqu'à « Explorateur a été bloqué » et cliquez sur **Ouvrir quand même**.
- **macOS 14 :** clic droit (ou Contrôle-clic) sur l'app → **Ouvrir**, puis **Ouvrir** encore.

C'est à faire une seule fois.

### Compiler soi-même

Prérequis : macOS 14 ou plus récent et les outils de développement Xcode (`xcode-select --install`).

```bash
git clone https://github.com/webselect/explorateur-mac.git
cd explorateur-mac
./build.sh --install
```

L'app est copiée dans `~/Applications/Explorateur.app` puis lancée. `./build.sh --release` produit l'app universelle et `build/Explorateur.dmg`. Une icône de dossier apparaît dans la barre des menus.

Au premier accès au Bureau, aux Documents ou aux Téléchargements, macOS demande l'autorisation : acceptez.

## Bogues et commentaires

- **Signaler un bogue ou proposer une idée :** menu **Aide → Signaler un problème…** dans l'app (le formulaire GitHub s'ouvre avec les versions déjà remplies), ou directement dans les [tickets GitHub](https://github.com/webselect/explorateur-mac/issues). Les tickets sont publics.
- **Message privé :** menu **Aide → Envoyer un commentaire…**, ou explorer@andreparent.com.

## Notes

- Traductions : `Resources/Localizable.xcstrings` (catalogue Xcode, ouvrable dans Xcode ou tout éditeur JSON). `./build.sh` y ajoute automatiquement les nouveaux textes du code ; ceux qui ne sont pas encore traduits s'affichent en français. Les traductions ont été faites par IA : une relecture par des locuteurs natifs est recommandée.

- ⌘E est réservé globalement par l'app : dans les autres apps, ⌘E (« Utiliser la sélection pour rechercher ») n'est plus disponible tant qu'Explorateur tourne.
- Démarrage automatique : un fichier `~/Library/LaunchAgents/io.github.webselect.explorateur.plist` est créé au premier lancement. Pour le désactiver : icône dans la barre des menus → « Ouvrir à l'ouverture de session ».
- Désinstaller : quitter complètement (⌥⌘Q), puis supprimer `Explorateur.app` (dans Applications ou `~/Applications`) et le fichier LaunchAgent ci-dessus.

## Essai gratuit et licence

**60 jours d'essai**, puis Explorateur **reste entièrement utilisable**.
Après l'essai, un rappel invite à acheter une licence (au plus une fois toutes les 5 heures, à l'ouverture
d'une fenêtre ; il se ferme d'un clic). Une clé de licence le supprime définitivement.

**Prix : 15 $, moins 5 $ par ami parrainé qui utilise Explorateur** (gratuit avec 3 amis ; l'ami n'a rien à payer).
Votre lien de parrainage est dans Explorateur → Licence…. Un ami parrainé compte après 3 jours d'utilisation.
Seuls un identifiant anonyme d'installation et le code de parrainage sont envoyés, une fois, et seulement si vous avez été parrainé.
Achat et licence gratuite : https://explorateur.andreparent.com.

- Saisir une clé : menu **Explorateur → Licence…** (ou l'icône dans la barre des menus → Licence…).
- Les clés sont signées (Ed25519) et vérifiées hors ligne, sans serveur ni connexion.

### Pour le vendeur : générer une clé

```bash
swift tools/license.swift make "Nom du client" "courriel@client.com"
```

La clé privée est dans `~/.config/explorateur/licence-privee.key` (jamais dans le dépôt).

### Pour l'éditeur : signer une version

`./build.sh --release` écrit aussi `build/Explorateur.dmg.sig`. Publiez les **deux** fichiers : sans la signature, l'app ignore la mise à jour.
Ensuite, mettez à jour la recette Homebrew : `./update.sh X.Y` dans le dépôt [homebrew-tap](https://github.com/webselect/homebrew-tap).
La clé privée est dans `~/.config/explorateur/mises-a-jour-privee.key` (jamais dans le dépôt). Gardez-en une copie : elle ne peut pas être remplacée.
**Sauvegardez-la** : sans elle, impossible de produire de nouvelles clés valides.
La page « Acheter une licence » se règle avec la clé `ExplorateurPurchaseURL` de `Info.plist`.

## Licence du code

MIT

## Marques

Windows et Explorateur de fichiers (File Explorer) sont des marques de Microsoft Corporation. Mac, macOS et Finder sont des marques d'Apple Inc. Ces noms servent seulement à décrire la compatibilité et l'ergonomie d'Explorateur, un logiciel indépendant qui n'est ni affilié à Microsoft ou à Apple, ni approuvé par ces entreprises. L'icône d'Explorateur est un dessin original (`tools/make_icon.swift`).
