# Mise en ligne

Django sur PythonAnywhere, la base sur Supabase, les fichiers sur Cloudflare R2. Les trois en Europe.
Aucune clé ni aucun mot de passe ne va dans Git, ni dans une conversation : seulement dans `backend/.env` du compte PythonAnywhere.

## 1. Supabase

1. Nouveau projet, région **Frankfurt (eu-central-1)**. Le mot de passe de la base se garde dans un gestionnaire de mots de passe.
2. **Désactiver la « Data API »**. Sans cela, les tables pourraient être lues sans passer par Django.
3. Bouton **Connect**, puis **Session pooler** (port 5432). L'adresse directe est en IPv6 : ne pas l'utiliser.

Un compte PythonAnywhere gratuit ne peut pas joindre Supabase : il ne sort que vers certains sites web. Il faut la formule payante.

## 2. Cloudflare R2

1. Bucket `authentic-sounds`, juridiction par défaut, emplacement Europe de l'Ouest, **accès public désactivé**.
2. Jeton d'API « Object Read & Write », limité à ce seul bucket.
3. Règle CORS, pour l'application web (remplacer l'adresse) :

```json
[
  {
    "AllowedOrigins": ["https://NOM.eu.pythonanywhere.com"],
    "AllowedMethods": ["GET"],
    "AllowedHeaders": ["range"],
    "ExposeHeaders": ["Content-Range", "ETag", "x-amz-meta-sha256"],
    "MaxAgeSeconds": 3600
  }
]
```

## 3. PythonAnywhere (console Bash)

```bash
git clone https://github.com/COMPTE/DEPOT.git code
python3.13 -m venv ~/venv
~/venv/bin/pip install -r ~/code/backend/requirements.txt
cp ~/code/backend/.env.example ~/code/backend/.env    # puis remplir la partie « En ligne »
chmod 600 ~/code/backend/.env
mkdir -p ~/code/backend/.secrets
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ~/code/backend/.secrets/jwt_private.pem
chmod 600 ~/code/backend/.secrets/jwt_private.pem
cd ~/code/backend
~/venv/bin/python manage.py check --deploy
~/venv/bin/python manage.py migrate
~/venv/bin/python manage.py collectstatic --noinput
```

`SECRET_KEY` : une valeur neuve, différente de celle du PC.

Onglet **Web** :

| Champ | Valeur |
|---|---|
| Code source | `/home/NOM/code/backend` |
| Virtualenv | `/home/NOM/venv` |
| Fichiers statiques | `/static/` vers `/home/NOM/code/backend/staticfiles` |
| Forcer HTTPS | oui |

Fichier WSGI :

```python
import sys

sys.path.insert(0, "/home/NOM/code/backend")
from config.wsgi import application  # noqa
```

Le site et l'application web (`mobile/build/site`) se copient dans le dossier donné par `SITE_ROOT`.

## 4. Apporter les données du PC

La base d'abord (`pg_dump`, puis `pg_restore` vers Supabase), les fichiers ensuite. Depuis le PC, avec les réglages en ligne :

```powershell
uv run python manage.py send_files             # compte, n'envoie rien
uv run python manage.py send_files --envoyer   # envoie ce qui manque ; peut être relancé
```

`send_files` contrôle l'empreinte de chaque fichier et n'efface rien sur le PC. L'application Android se publie ensuite avec `publish_app`.

## À vérifier une fois en ligne

- Écouter et avancer dans un chant : Android, Chrome, Safari sur iPhone.
- Télécharger, couper le réseau, reprendre.
- Une partition refusée à un choriste et à un visiteur.
- `https://PROJET.supabase.co/rest/v1/` ne donne accès à aucune table.
- L'adresse IP vue par la limite de tentatives (`auth`) est bien celle du visiteur.
