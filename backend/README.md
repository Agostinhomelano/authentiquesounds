# Backend Authentic Sounds

API Django : comptes, rôles et structures de l'Église. La bibliothèque musicale vient ensuite.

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
| `tests` | Tests de tous les modules |

`accounts/services.py` contient les règles des comptes. L'API et `/admin/` passent toutes les deux par lui pour changer un rôle.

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
| GET `users/`, `users/{id}/` | administrateur | Membres |
| POST `users/{id}/role/` | administrateur | Change un rôle, motif obligatoire |
| GET `fields/`, `districts/`, `flocks/`, `communities/`, `ministries/` | tous | Listes de l'inscription |
| POST, PATCH sur ces listes | administrateur | Crée, modifie, archive |

## Limites connues

- PostgreSQL est prévu en production, mais les tests n'ont tourné que sur SQLite.
- La règle « une bergerie et sa communauté sont dans le même district » est vérifiée par Django, pas encore par la base elle-même.
- Les e-mails partent pendant la requête. Une mesure fine du temps de réponse pourrait donc révéler si une adresse a un compte. L'envoi passera en tâche de fond avec Celery.
- Les compteurs de limitation par adresse IP sont en mémoire, propres à chaque processus. Il faudra Redis en production.
