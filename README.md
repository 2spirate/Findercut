# FinderCut

https://github.com/user-attachments/assets/51506876-95bd-4f6e-bf40-fb92dfaa59a2

*Voix de synthèse. Les fichiers et les fenêtres montrés sont fictifs.*

Petite application macOS (barre des menus) qui apporte le comportement de Windows au Finder :

- **⌘X** sur un ou plusieurs fichiers du Finder les marque comme « coupés » (un compteur apparaît à côté de l'icône ciseaux dans la barre des menus).
- **⌘V** dans un autre dossier du Finder les **déplace** (le Finder affiche sa boîte de dialogue habituelle en cas de doublon).
- **⌘C / ⌘V** continue de copier normalement, et **⌘X / ⌘V** gardent leur rôle habituel dans les champs de texte (renommage, recherche, Spotlight…).

## Télécharger / installer

> Le fichier fourni fonctionne uniquement sur les Mac Apple Silicon (M1 ou plus récent), avec macOS 13 ou plus.

### Option A — depuis GitHub Releases (recommandé pour les utilisateurs)

1. Récupérer `FinderCut-1.0.zip` dans la section **Releases** du dépôt (ou dans `dist/` en local).
2. Décompresser puis glisser `FinderCut.app` dans le dossier **Applications**.
3. Au premier lancement, macOS peut bloquer l'app (signature ad hoc, non notariée) :
   - ouvrir **Réglages Système › Confidentialité et sécurité**, descendre jusqu'au message concernant FinderCut et cliquer sur **Ouvrir quand même**, ou
   - en ligne de commande : `xattr -dr com.apple.quarantine /Applications/FinderCut.app`.
4. Ouvrir FinderCut. Une demande d'autorisation **Accessibilité** apparaît : cliquer sur *Ouvrir les Réglages Système*, activer **FinderCut** dans *Confidentialité et sécurité › Accessibilité*, puis saisir son mot de passe si demandé.
5. C'est prêt : l'icône ciseaux apparaît dans la barre des menus.

> Pour une diffusion sans avertissement à un large public, il faut une signature **Developer ID** + **notarisation** Apple (compte Apple Developer payant). Sinon, l'option B (compiler soi-même) reste la plus fiable.

### Option B — compiler soi-même depuis les sources

```bash
git clone https://github.com/2spirate/Findercut.git
cd Findercut
bash build.sh
open dist/FinderCut.app
```

Prérequis : Mac Apple Silicon (M1 ou plus récent), macOS 13+, Xcode / Swift 5.9+.

> Si l'app est reconstruite, macOS peut redemander l'autorisation (signature ad hoc) : désactiver/réactiver FinderCut dans Accessibilité si besoin.

## Limites connues

- Contrairement à Windows, les icônes des fichiers coupés ne sont pas grisées dans le Finder ; seul le compteur dans la barre des menus l'indique.
- La coupe est consommée après le collage (le presse-papiers est vidé, comme sur Windows).
- Si FinderCut est quitté entre-temps, la coupe est perdue (les fichiers restent dans le presse-papiers en mode copie classique).

## Structure du projet

- `Sources/FinderCut/AppDelegate.swift` : toute la logique (event tap clavier, presse-papiers, barre des menus).
- `Sources/FinderCut/main.swift` : point d'entrée de l'app.
- `Resources/Info.plist` : informations du bundle (`LSUIElement`, identifiant `com.island.findercut`).
- `scripts/make_icon.swift` : génération de l'icône.
- `build.sh` : compilation + assemblage de `dist/FinderCut.app`.
- `swift build -c release` : compilation seule.

## Licence

MIT — voir [`LICENSE`](LICENSE).
