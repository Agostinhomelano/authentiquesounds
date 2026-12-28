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
| `lib/features/library` | Accueil, bibliothèque, recherche, fiche, paroles |
| `lib/features/downloads` | File de téléchargement, limite d'espace, Wi-Fi uniquement |
| `lib/features/profile` | Profil et déconnexion |
| `assets/art` | Emblème et pochettes des maquettes |

## Mémoire du téléphone

Les écrans lisent toujours les chants dans la base du téléphone, jamais directement sur le réseau. À l'ouverture, au retour dans l'application ou quand on tire la page, `features/library/repository.dart` demande au serveur ce qui a changé depuis le dernier numéro reçu. Un autre `API_URL` recommence tout à zéro, une fois ce serveur joint.

`web/sqlite3.wasm` et `web/drift_worker.js` viennent du paquet Drift et servent seulement aux essais dans Chrome. Les remplacer quand Drift change de version.

## Téléchargements

`features/downloads/downloads.dart` télécharge un fichier à la fois vers un « .part », reprend au même octet après une coupure et contrôle l'empreinte avant de le rendre disponible. Le réseau et l'espace libre viennent de `DevicePlugin.kt`, sans module extérieur. Application fermée, la file attend la réouverture. Seuls les audios se téléchargent : les partitions suivront avec leur lecteur.

`flutter test --dart-define=CAPTURES=true test/downloads_pages_test.dart` range des images de ces écrans dans `build/captures`.

## Dépendances

| Paquet | Pourquoi |
|---|---|
| `flutter_riverpod` | État de l'application, prévu au brief |
| `go_router` | Navigation, prévu au brief |
| `http` | Appels à l'API |
| `flutter_secure_storage` | Garde la session chiffrée sur le téléphone |
| `crypto` | Contrôle l'empreinte SHA-256 des fichiers téléchargés |
| `drift`, `path_provider` | Base du téléphone : fiches et paroles sans réseau |
| `flutter_svg` | Icônes, emblème et pochettes dessinés dans les maquettes |

`drift_dev` et `build_runner` servent seulement au développement. Après un changement dans `lib/core/storage/database.dart`, relancer `dart run build_runner build`. Une table modifiée demande aussi d'augmenter `schemaVersion` et d'écrire la migration.

Les polices Figtree et Gloock sont dans l'application, sous licence OFL. Elles marchent donc sans réseau.

## Limites connues

- Fiches et paroles marchent sans réseau. Un audio téléchargé aussi ; sinon il vient d'Internet.
- Le lecteur de partitions n'est pas encore branché.
- La version publiée devra être signée avec une vraie clé, à créer avant la mise en ligne.
