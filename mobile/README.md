# Application Authentic Sounds

Application Flutter pour Android. Elle se lance aussi dans Chrome, pour la développer sans téléphone.

## Lancer

Démarre d'abord le [backend](../backend/README.md), puis, dans `mobile` :

```powershell
flutter pub get
flutter run -d chrome
```

`web_dev_config.yaml` relaie `/api` vers `http://localhost:8000`. Pour voir des chants, lance `uv run python manage.py seed_demo` dans `backend`.

| Où | Adresse du serveur |
|---|---|
| Chrome | relayée, rien à régler |
| Émulateur Android | `http://10.0.2.2:8000`, par défaut |
| Vrai téléphone ou production | `--dart-define=API_URL=https://…` |

## Tester

```powershell
flutter analyze
flutter test
```

## Organisation

| Dossier | Rôle |
|---|---|
| `lib/app.dart` | Navigation et barre du bas |
| `lib/core` | Couleurs, composants, icônes, liaison avec l'API |
| `lib/features/auth` | Présentation, connexion, inscription, code e-mail |
| `lib/features/library` | Accueil, bibliothèque, recherche, fiche, images, paroles, partitions |
| `lib/features/lists` | Playlists et événements (`ACTIVITY` dans l'API) |
| `lib/features/update` | Nouvelle version de l'application |
| `lib/features/admin` | Paroles corrigées, pour l'administrateur |
| `lib/features/downloads` | File de téléchargement, limite d'espace, Wi-Fi uniquement |
| `lib/features/profile` | Menu à trois points, profil, paramètres et déconnexion |
| `assets/art` | Emblème et pochettes des maquettes |

## Mémoire du téléphone

Les écrans lisent toujours les chants dans la base du téléphone, jamais directement sur le réseau. À l'ouverture, au retour dans l'application ou quand on tire la page, `features/library/repository.dart` demande au serveur ce qui a changé depuis le dernier numéro reçu. Un autre `API_URL` recommence tout à zéro, une fois ce serveur joint.

`web/sqlite3.wasm` et `web/drift_worker.js` viennent du paquet Drift et servent seulement aux essais dans Chrome. Les remplacer quand Drift change de version.

## Téléchargements

`features/downloads/downloads.dart` télécharge un fichier à la fois vers un « .part », reprend au même octet après une coupure et contrôle l'empreinte avant de le rendre disponible. Le réseau et l'espace libre viennent de `DevicePlugin.kt`, sans module extérieur. Application fermée, la file attend la réouverture. Chaque audio et chaque partition se télécharge seul ou avec le reste. Le réseau mobile sert aussi, sauf si « Wi-Fi uniquement » est activé.

`flutter test --dart-define=CAPTURES=true test/downloads_pages_test.dart` range des images de ces écrans dans `build/captures`.

## Publier une nouvelle version

1. Augmenter les deux numéros de `version` dans `pubspec.yaml` (par exemple `0.3.0+3`).
2. Dans `mobile` : `python tool/build_apk.py https://10.176.12.116:8090` (l'adresse du serveur, ou plusieurs séparées par une virgule s'il change de réseau ; `--public` s'il a un certificat public).
3. Dans `backend` : `python manage.py publish_app ../mobile/build/app/outputs/apk/release --notes "Ce qui change"`.

Les téléphones l'annoncent à l'ouverture de l'application, sur l'accueil et dans les paramètres. `features/update/update.dart` télécharge le fichier avec l'accord de l'usager, contrôle son empreinte, puis ouvre l'installateur d'Android. Android refuse une version signée avec une autre clé que celle déjà installée.

## Relier les téléphones au PC, chiffré

1. Dans `backend`, avec toutes les adresses du PC, une par réseau : `python manage.py make_certificate 10.176.12.116 192.168.1.79`. Le fichier prend le nom de la première. Les clés restent dans `.secrets`, hors de Git. Garder `authority.key` : sans elle, il faudrait réinstaller une version sur chaque téléphone.
2. Dans `mobile` : `python tool/share.py 10.176.12.116`. Un nouveau téléphone ouvre `http://10.176.12.116:8090` pour installer l’application. Ajouter `--old` tant que des téléphones ont une version d'avant 0.7.0, qui parle encore en clair.

## Dépendances

| Paquet | Pourquoi |
|---|---|
| `flutter_riverpod` | État de l'application, prévu au brief |
| `go_router` | Navigation, prévu au brief |
| `http` | Appels à l'API |
| `flutter_secure_storage` | Garde la session chiffrée sur le téléphone |
| `crypto` | Contrôle l'empreinte SHA-256 des fichiers téléchargés |
| `drift`, `path_provider` | Base du téléphone : fiches et paroles sans réseau |
| `image_picker` | Choisir la photo d'un chant |
| `flutter_svg` | Icônes, emblème et pochettes dessinés dans les maquettes |

`drift_dev` et `build_runner` servent seulement au développement. Après un changement dans `lib/core/storage/database.dart`, relancer `dart run build_runner build`. Une table modifiée demande aussi d'augmenter `schemaVersion` et d'écrire la migration.

Les polices Figtree et Gloock sont dans l'application, sous licence OFL. Elles marchent donc sans réseau.

## Limites connues

- Fiches et paroles marchent sans réseau. Un audio téléchargé aussi ; sinon il vient d'Internet.
- Le lecteur de partitions utilise le `PdfRenderer` d'Android : il ne marche pas dans Chrome.
- L'APK est encore signé avec la clé d'essai de ce PC. La vraie clé est à créer avant de donner l'application aux membres : en changer ensuite oblige chacun à désinstaller.

## Le site

`python tool/build_web.py` assemble dans `build/site` la présentation (`site/`) et l’application web sous `/app/`. `python tool/web.py` l’ouvre sur http://localhost:8080.

`site/sw.js` garde le site pour l’ouvrir sans Internet. Les chants téléchargés sont dans une réserve à part, « chants », qu’une mise à jour n’efface pas.
