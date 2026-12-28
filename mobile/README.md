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
| `lib/features/profile` | Profil et déconnexion |
| `assets/art` | Emblème et pochettes des maquettes |

## Dépendances

| Paquet | Pourquoi |
|---|---|
| `flutter_riverpod` | État de l'application, prévu au brief |
| `go_router` | Navigation, prévu au brief |
| `http` | Appels à l'API |
| `flutter_secure_storage` | Garde la session chiffrée sur le téléphone |
| `flutter_svg` | Icônes, emblème et pochettes dessinés dans les maquettes |

Les polices Figtree et Gloock sont dans l'application, sous licence OFL. Elles marchent donc sans réseau.

## Limites connues

- Les chants viennent encore du réseau. La base du téléphone (Drift) et la lecture hors ligne arrivent avec la phase 5. Seul `features/library/repository.dart` devra changer.
- Le lecteur audio et le lecteur de partitions ne sont pas encore branchés.
- La version publiée devra être signée avec une vraie clé, à créer avant la mise en ligne.
