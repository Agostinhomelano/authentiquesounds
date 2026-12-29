# Décisions du projet

Ce fichier fait foi. Toute nouvelle décision s'ajoute ici avec sa date.

## Validées

| N° | Décision | Date | Conséquence technique |
|---|---|---|---|
| D1 | Le nom de l'Église est « Église Nouvelle Apostolat Authentique (ENAA) » | 28/12/2026 | Remplace les autres orthographes du brief et des planches |
| D2 | Un membre peut n'avoir aucun ministère | 28/12/2026 | `ministry_id` facultatif, « Aucun ministère » par défaut |
| D3 | Le formulaire s'adapte au sexe : pour « F », le ministère n'est pas affiché | 28/12/2026 | Champ `sex` obligatoire. L'API refuse un ministère si `sex = F` |
| D4 | Connexion par e-mail et mot de passe, avec un code envoyé par e-mail, tant que c'est gratuit | 28/12/2026 | E-mail unique et vérifié. Le téléphone reste une information du profil |
| D5 | Le visiteur écoute et lit, mais ne télécharge pas | 28/12/2026 | Le téléchargement exige un compte, contrôle côté serveur |
| D6 | Les maquettes sont validées | 28/12/2026 | Référence pour la phase Flutter |
| D7 | Publication automatique après contrôles techniques | Brief | Aucune validation humaine systématique |
| D8 | Infrastructure locale et Cloud | Brief | Voir le dossier d'architecture |
| D9 | Un chant peut n'avoir que ses paroles, et les paroles se lisent seules | 28/12/2026 | Troisième type de ressource, `LYRICS`, stocké en texte et sans fichier |
| D10 | Les voix peuvent être divisées : Soprano 1, Soprano 2, et de même pour les autres | 28/12/2026 | Chaque division est rattachée à sa voix principale. L'administrateur peut en ajouter |
| D11 | Playlists personnelles et événements (concert, répétition) | 29/12/2026 | Une liste est privée. Seul un dirigeant ou un administrateur peut montrer un événement à tous. Les deux sont en tête de la bibliothèque, et sur l'accueil |
| D12 | L'image d'un chant est la première page de sa partition, remplaçable | 29/12/2026 | Par l'administrateur, ou par la personne qui a publié dans ce chant |
| D13 | Chaque membre corrige ou ajoute des paroles pour lui seul | 29/12/2026 | La personne qui a posté corrige pour tous. L'administrateur voit tout, publie, modifie, supprime et annule |
| D14 | Le Wi-Fi et les données mobiles servent aux téléchargements | 29/12/2026 | « Wi-Fi uniquement » devient une option des paramètres |
| D15 | L'application montre seulement les voix qui existent | 29/12/2026 | Remplace la mention « Absente » de la maquette |
| D16 | L'application propose elle-même ses mises à jour | 29/12/2026 | L'usager voit la taille et accepte. Android demande toujours son accord pour installer |
| D17 | Une partition téléchargée est aussi copiée dans les Téléchargements du téléphone | 29/12/2026 | Un compte est nécessaire. Cette copie reste même si le chant est retiré ou la session fermée |
| D18 | Le lecteur enchaîne les chants de la liste d'où l'écoute est partie | 29/12/2026 | Même voix si elle existe, sinon le chœur complet. Les chants sans audio sont sautés ; hors connexion, ceux qui ne sont pas téléchargés aussi |
| D19 | Onglets : Accueil, Bibliothèque, Recherche, Playlists. Le profil, les téléchargements et les paramètres sont dans le menu à trois points | 29/12/2026 | Le mot de passe, la déconnexion et l'administration sont dans les paramètres |
| D20 | Textes courts, adressés au membre : ni « serveur », ni détail technique | 29/12/2026 | Hors connexion, un seul message bref, sans bandeau |

### Paroles

Les paroles appartiennent à une version du chant, pas à une voix : elles sont communes à tous les pupitres. Elles suivent le même parcours qu'un audio ou une partition (contributeur, statut, signalement). Comme c'est du texte, elles sont synchronisées avec la fiche du chant et restent lisibles hors ligne sans téléchargement.

### Envoi des e-mails

Brevo propose [300 e-mails gratuits par jour](https://help.brevo.com/hc/en-us/articles/208580669), avec la mention « Sent with Brevo » en bas des messages. L'envoi passe par SMTP standard : changer de fournisseur ne touche que la configuration. En développement, les e-mails s'affichent dans la console.

Limites à prévoir : au-delà du quota, les inscriptions du jour attendent. L'inscription exige donc Internet, même au temple.

## Encore ouvertes

| N° | Question | Proposition | À trancher avant |
|---|---|---|---|
| O1 | Publication faite au temple sans Internet : visible tout de suite sur le Wi-Fi local ? | Non en version 1, elle attend le Cloud | Phase 7 |
| O2 | Un serveur local ou un par communauté ? | Commencer par un seul | Phase 7 |
| O3 | Qui garantit le droit de diffuser un chant protégé ? | Case de confirmation et retrait sur demande | Phase 6 |
| O4 | Slogan | « Une voix, une Église, une harmonie » | Phase 4 |
| O5 | Tutoiement ou vouvoiement | Tutoiement, comme sur les maquettes validées | Phase 4 |
| O6 | Fichier source du logo officiel | À fournir par l'Église (SVG ou PDF) | Phase 4 |
