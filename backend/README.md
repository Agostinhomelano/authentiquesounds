# Backend Authentic Sounds

API Django : comptes, rôles, structures de l'Église, bibliothèque musicale, publication et modération.

## Installer

Il faut Python 3.13 et [uv](https://docs.astral.sh/uv/). Toutes les commandes se lancent dans `backend`.

```powershell
uv sync
Copy-Item .env.example .env
uv run python manage.py migrate
uv run python manage.py seed_demo
uv run python manage.py createsuperuser
uv run python manage.py runserver
```

Sans uv, avec pip seulement :

```powershell
python -m venv .venv
.venv\Scripts\python -m pip install -r requirements.txt
Copy-Item .env.example .env
.venv\Scripts\python manage.py migrate
.venv\Scripts\python manage.py runserver
```

- Documentation interactive de l'API : http://localhost:8000/api/v1/docs/
- Administration : http://localhost:8000/admin/

En développement, les codes envoyés par e-mail s'affichent dans la console du serveur.

## Tester

```powershell
uv run pytest
uv run ruff check .
```

## Organisation

| Dossier | Rôle |
|---|---|
| `config` | Réglages, adresses, clé de signature des jetons |
| `common` | Identifiants UUIDv7, base des tables synchronisées, permissions |
| `organizations` | Champs, districts, bergeries, communautés, ministères |
| `accounts` | Membres, codes e-mail, connexion, rôles |
| `library` | Chants, versions, voix, audios, partitions et paroles : recherche et lecture |
| `media` | Contrôle des fichiers, stockage par empreinte, envoi avec reprise |
| `contributions` | Publication, doublons possibles, signalements, paroles corrigées ou ajoutées |
| `playlists` | Playlists et listes d'activité |
| `audit` | Journal des décisions |
| `tests` | Tests de tous les modules |

`accounts/services.py` contient les règles des comptes. L'API et `/admin/` passent toutes les deux par lui pour changer un rôle.

`contributions/services.py` contient les règles de publication et de modération. Rien n'est jamais effacé ni fusionné sans la décision d'une personne.

Les fichiers musicaux vont dans `storage/` (variable `MEDIA_ROOT`), hors de Git. Ce dossier doit être sauvegardé avec la base.

## Points d'entrée

Préfixe : `/api/v1/`

| Méthode et adresse | Qui | Effet |
|---|---|---|
| POST `auth/register/` | tous | Crée un choriste, envoie un code |
| POST `auth/verify-email/` | tous | Vérifie le code, ouvre la session |
| POST `auth/resend-code/` | tous | Renvoie un code |
| POST `auth/login/` | tous | Ouvre la session |
| POST `auth/refresh/`, `auth/logout/` | tous | Renouvelle ou ferme la session |
| POST `auth/password/reset/`, puis `confirm/` | tous | Mot de passe oublié |
| GET, PATCH `me/` et POST `me/password/` | membre | Son profil |
| PUT, DELETE `me/photo/`, GET `users/{id}/photo/` | membre | Changer sa photo ; voir celle d'un membre |
| GET, POST, DELETE `me/leader-request/` | membre | Suivre, envoyer ou annuler sa demande pour être dirigeant |
| GET `leader-requests/`, POST `leader-requests/{id}/accept/` ou `refuse/` | dirigeant (son périmètre), administrateur | Demandes en attente. Jamais la sienne |
| GET `users/`, `users/{id}/` | administrateur | Membres |
| POST `users/{id}/role/` | administrateur | Change un rôle et, pour un dirigeant, son niveau. Motif obligatoire. `ADMIN` et `SOUS_ADMIN` : administrateur principal seulement |
| GET `fields/`, `districts/`, `flocks/`, `communities/`, `ministries/` | tous | Listes de l'inscription |
| POST, PATCH sur ces listes | administrateur | Crée, modifie, archive |
| POST `voices/`, PATCH `voices/{id}/` | administrateur | Ajoute ou renomme une voix. `parent` = code de la voix principale (`S` pour Soprano 3) |
| GET `works/`, `works/{id}/`, `voices/`, `categories/` | tous | Recherche, fiche d'un chant, listes |
| GET `works/changes/?since=N` | tous | Chants changés ou retirés après le numéro N, par 100 |
| GET `resources/{id}/files/{page}/` | tous ; partitions : dirigeant, administrateur | Écouter ou lire en ligne |
| GET `resources/{id}/files/{page}/download/` | membre ; partitions : dirigeant, administrateur | Télécharger |
| GET, POST `contributions/` | dirigeant | Ses publications, en envoyer une. `version_label` crée une autre version complète, ou reprend celle de ce nom |
| GET `contributions/similar/?title=` | dirigeant | Chants au titre proche |
| PATCH `resources/{id}/` | dirigeant (les siennes), administrateur | Corriger nom, interprètes, paroles, voix (`null` = chœur complet) |
| PUT `resources/{id}/files/` | dirigeant (les siennes), administrateur | Remplacer tous les fichiers. L'ancien média reste sur le disque |
| DELETE `resources/{id}/` | dirigeant (les siennes), administrateur | Mettre un contenu à la corbeille |
| GET, PATCH, DELETE `works/{id}/edit/` | administrateur, dirigeant qui a tout publié dans ce chant | Ce que je peux changer ; corriger la fiche ; mettre le chant à la corbeille |
| GET `trash/`, POST `trash/{id}/restore/` | administrateur | Corbeille. Chaque contenu retrouve son statut d'avant |
| POST `resources/{id}/report/` | membre | Signaler |
| POST `resources/{id}/status/` | administrateur | Masquer, archiver, republier, motif obligatoire |
| GET `reports/`, POST `reports/{id}/resolve/` | administrateur | Signalements |
| GET `duplicates/`, POST `duplicates/{id}/decide/` ou `undo/` | administrateur | Doublons, annulables 30 jours. Les fichiers en attente ont une adresse signée (`?key=`), valable 1 h, pour les écouter avant de décider |
| GET `app/latest/`, `app/file/` | tous | Dernière version de l'application, publiée avec `manage.py publish_app` |
| GET `works/{id}/cover/` | tous | Image du chant |
| PUT, DELETE `works/{id}/cover/edit/` | administrateur, dirigeant qui a publié dans ce chant | Changer l'image, ou revenir à la partition |
| GET, POST `lists/`, PATCH, DELETE `lists/{id}/` | membre (les siennes) | Playlists et activités. Une activité partagée est lisible par tous |
| PUT, DELETE `lists/{id}/works/{chant}/` | propriétaire de la liste | Ajouter ou retirer un chant |
| PUT, DELETE `favorites/{chant}/` | membre | Le cœur. La liste des favoris (`kind` = `FAVORITE`) se lit avec `lists/` |
| GET `lyrics/mine/`, PUT, DELETE `versions/{id}/lyrics/mine/` | membre | Ses paroles, pour lui seul |
| GET `lyrics/copies/`, PATCH, DELETE `lyrics/copies/{id}/`, POST `publish/` | administrateur | Paroles des membres : modifier, supprimer, donner à tous |
| GET `lyrics/edits/`, POST `lyrics/edits/{id}/undo/` | administrateur | Corrections faites pour tous, et retour en arrière |

### Suivre les changements

Le téléphone garde `seq` et le renvoie dans `since`. Tant que `more` est vrai, il redemande. `removed` liste les chants à retirer, et `reset` lui demande de vider son catalogue avant d'appliquer la réponse. Les numéros sont donnés par `library/changes.py` à chaque enregistrement : une modification faite avec `QuerySet.update()` ou en SQL n'est pas vue, il faut alors appeler `mark()`.

### Publier

Envoi `multipart/form-data` avec l'en-tête `Idempotency-Key` (un UUID gardé pour chaque nouvel essai). Un envoi contient un seul contenu : un audio, une partition ou des paroles. Une partition peut avoir plusieurs feuilles (PDF et photos mélangés, 100 pages au plus) ; `POST resources/{id}/files/` en ajoute à la suite, pour son auteur ou un administrateur. `distinct_from` liste les chants au titre proche déjà écartés : seul un fichier identique repose alors la question. `rights` garde la déclaration du droit de partager. Réponses 409 à traiter dans l'application :

| `code` | Sens | Suite |
|---|---|---|
| `already_published` | Même contenu, même version, même voix | Ouvrir l'existant |
| `similar_found` | Titre proche ou contenu identique ailleurs | Rattacher, ou renvoyer avec `similar_choice` = `DISTINCT` ou `UNSURE` |
| `lyrics_exist` | La version a déjà des paroles publiées | Les modifier ou créer une version |
| `in_trash` | Le chant est dans la corbeille | Un administrateur le restaure d'abord |

## Limites connues

- Sans `DATABASE_URL`, le backend utilise SQLite, pratique pour essayer. PostgreSQL reste la référence : les tests passent sur les deux.
- La règle « une bergerie et sa communauté sont dans le même district » est vérifiée par Django, pas encore par la base elle-même.
- Les e-mails partent pendant la requête. Une mesure fine du temps de réponse pourrait donc révéler si une adresse a un compte. L'envoi passera en tâche de fond avec Celery.
- Les compteurs de limitation par adresse IP sont en mémoire, propres à chaque processus. Il faudra Redis en production.
- Un envoi coupé recommence depuis le début : la reprise au milieu d'un fichier viendra avec la phase hors ligne.
- La taille totale d'une requête sera à limiter aussi sur le serveur web, avant Django.
