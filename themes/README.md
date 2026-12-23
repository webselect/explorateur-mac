# Thèmes d'Explorateur

*[English below](#explorateur-themes)*

Galerie et créateur en ligne : **https://explorateur.andreparent.com/themes** (Explorateur 1.4 ou plus récent).

## Fabriquer un thème

**Sans rien écrire :** utilisez le créateur en ligne, puis ouvrez le fichier téléchargé.

**Dans un éditeur de texte :** dans l'app, choisissez **Affichage → Thème → Enregistrer ce thème pour le modifier…**, changez les valeurs, enregistrez, puis double-cliquez sur le fichier. Rouvrez-le après chaque changement pour voir le résultat.

Un thème est un fichier `.explorateurtheme` (du JSON). Il ne contient que des réglages : ni programme, ni image.

| Champ | Valeurs |
|---|---|
| `format` | `1` |
| `id` | minuscules, chiffres et tirets ; unique ; c'est aussi le nom du fichier |
| `name`, `author` | 40 caractères au plus |
| `appearance` | `light` ou `dark` |
| `colors` | `chrome` (barres), `sidebar` (volet), `content` (fichiers), `field` (champs), `accent`, au format `#RRGGBB` |
| `layout` | `classic`, `mirrored` (volet à droite, commandes en bas), `fullSidebar` (volet sur toute la hauteur) |
| `icons` | `style` : `system`, `outline` (au trait) ou `paper` (papier) ; `folder` et `folder2` : les deux couleurs des dossiers |
| `symbolWeight` | `light`, `regular` ou `semibold` |
| `symbols` | icône des boutons : `back`, `forward`, `up`, `refresh`, `new`, `cut`, `copy`, `paste`, `rename`, `share`, `delete`. Noms de l'app gratuite SF Symbols d'Apple |

Visez un bon contraste : le texte est noir sur un thème clair et blanc sur un thème sombre.

## Partager ou vendre

[Proposez votre thème](https://github.com/webselect/explorateur-mac/issues/new?template=theme.yml), ou ouvrez une « pull request ».

- **Gratuit :** le fichier va dans `themes/`. Tout le monde peut l'utiliser et le partager.
- **Payant :** vous le vendez sur votre propre boutique, au prix que vous voulez, sans commission. La galerie montre l'aperçu, le prix et un lien vers votre boutique (`themes/paid/<id>.json`, avec `price` et `buy`). Vous êtes le vendeur : paiement, taxes, remboursements et soutien. Un thème n'est pas protégé contre la copie.

**Règles :** votre propre création, sans logo, marque ni nom d'une autre entreprise. Un thème peut être refusé ou retiré.

---

# Explorateur themes

Gallery and online maker: **https://explorateur.andreparent.com/en/themes** (Explorateur 1.4 or later).

## Make a theme

**Without writing anything:** use the online maker, then open the downloaded file.

**In a text editor:** in the app, choose **View → Theme → Save this theme to edit it…**, change the values, save, then double-click the file. Open it again after each change to see the result.

A theme is an `.explorateurtheme` file (JSON). It only holds settings: no program, no images. The fields are in the table above: `appearance` is `light` or `dark`; `colors` are for the bars, sidebar, file area, fields and accent; `layout` places the sidebar and commands; `icons.style` is `system`, `outline` or `paper`; `symbols` takes names from Apple's free SF Symbols app.

Aim for good contrast: text is black on a light theme and white on a dark one.

## Share or sell

[Submit your theme](https://github.com/webselect/explorateur-mac/issues/new?template=theme.yml), or open a pull request.

- **Free:** the file goes in `themes/`. Anyone may use and share it.
- **Paid:** you sell it on your own shop, at your price, with no commission. The gallery shows the preview, the price and a link to your shop. You are the seller: payment, taxes, refunds and support. Themes are not copy-protected.

**Rules:** your own work, with no other company's logo, trademark or name. A theme may be refused or removed.
