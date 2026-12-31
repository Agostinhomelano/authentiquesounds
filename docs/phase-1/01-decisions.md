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
| D21 | Supprimer met à la corbeille ; il n'y a pas de suppression définitive | 29/12/2026 | Le dirigeant supprime ce qu'il a publié, l'administrateur tout. Seul l'administrateur restaure |
| D22 | Ajouter se fait en deux temps : cocher, puis « Valider » | 29/12/2026 | Playlists, événements et image d'un chant. Quitter sans valider ne change rien |
| D23 | Le logo et le nom sont en haut de l'accueil, le logo sur chaque onglet | 29/12/2026 | On reconnaît l'application dès l'ouverture |
| D24 | Ajouter un chant en trois étapes : le chant, ses contenus, vérifier | 29/12/2026 | Un titre proche propose de compléter le chant connu. Le droit de partager est déclaré, et gardé avec l'envoi |
| D25 | Un choriste, homme ou femme, peut demander à être dirigeant, à l'inscription ou dans son profil | 29/12/2026 | Un seul accord suffit : un dirigeant de sa communauté, de sa bergerie ou de son district, ou un administrateur. Personne ne répond à sa propre demande. Un dirigeant ne nomme toujours personne directement |
| D26 | Un dirigeant dirige une communauté, une bergerie ou un district, fixé avec son rôle | 29/12/2026 | Une demande acceptée donne la communauté ; un administrateur change le niveau. Changer sa communauté dans son profil ne déplace pas ce qu'on dirige |
| D27 | Le sous-administrateur a les droits de l'administrateur, sauf nommer ou retirer un administrateur | 29/12/2026 | Il n'entre pas dans `/admin/`. Aucune suppression définitive d'une personne n'existe dans l'application |
| D28 | Photo de profil facultative, visible par les membres connectés seulement | 29/12/2026 | Elle paraît aussi à côté des chants partagés. Une photo remplacée ou retirée est effacée |
| D29 | Un cœur sur chaque chant ; les favoris sont en tête des playlists | 29/12/2026 | Il faut un compte. Le dernier chant aimé vient en premier |
| D30 | Une personne qui hésite sur un titre proche répond « Je ne suis pas sûr » : le chant attend, caché, la décision d'un administrateur | 29/12/2026 | Tous les contenus envoyés dans ce chant attendent avec lui. L'administrateur peut écouter ou lire avant de décider, et annuler pendant 30 jours |
| D31 | Un membre connecté signale un problème en touchant une raison ; un administrateur classe ou retire le contenu | 29/12/2026 | Retirer met à la corbeille, donc rien n'est perdu |
| D32 | On passe d'un onglet à l'autre en glissant le doigt | 29/12/2026 | Seulement entre les quatre onglets du bas |
| D33 | Ouverture animée de moins de deux secondes ; lignes et images grisées pendant les chargements | 29/12/2026 | Sans mouvement si le téléphone demande de réduire les animations |
| D34 | Les partitions sont réservées aux dirigeants et aux administrateurs | 29/12/2026 | Précise D5 et D17. Visiteurs et choristes gardent les audios et les paroles ; un choriste corrige toujours les paroles pour lui seul (D13). Django refuse les fichiers. L'image d'un chant tirée de sa partition (D12) est rendue illisible |
| D35 | Un chant a autant de versions complètes qu'on veut : autre enregistrement, autre partition | 29/12/2026 | « Ajouter une autre version » dans l'ajout d'un chant. Chaque version a un nom. Sans paroles à elle, une version montre celles du chant |
| D36 | Une page de partition ou une image déjà vue reste prête en mémoire | 29/12/2026 | Au plus 48 Mo de pages et 16 Mo d'images ; les pages voisines se préparent d'avance |
| D37 | Un audio se coupe sur le téléphone avant l'envoi : début, fin, passages gênants. D'une vidéo, seul le son est gardé | 29/12/2026 | Le son est recopié sans être refait : même qualité, sans module de plus. MP3, WAV et MP4/M4A (AAC). Le fichier d'origine ne change pas. Une coupe retire tout le son du passage ; enlever un bruit mêlé aux voix demandera un modèle |
| D38 | Le compte reste ouvert sur le téléphone, même quand la session a expiré | 29/12/2026 | Le contenu gardé reste utilisable ; seule la reconnexion rouvre le serveur. Un mot de passe changé, un compte bloqué ou « Se déconnecter » ferment vraiment. Un jeton de renouvellement reste valable jusqu'à ce que le suivant serve : une réponse perdue ne déconnecte plus |
| D39 | Chiffrement des échanges | 29/12/2026 | Tout passe en HTTPS (TLS 1.2 ou plus), audios et images compris. Le serveur d’essai a son propre certificat, et l’application n’accepte que lui. En ligne, un certificat public le remplacera. Ce n’est pas du bout en bout : le serveur doit lire les chants pour les chercher et les distribuer. |
| D40 | Un téléphone par compte | 29/12/2026 | Se connecter sur un téléphone ferme le précédent, au plus tard en 15 minutes. Le navigateur reste permis à côté. Le contrôle est dans Django. |
| D41 | Audios du téléphone | 29/12/2026 | L’ajout d’un audio montre la liste des audios du téléphone, avec recherche. L’accès est demandé à ce moment-là. Le choix de fichiers reste possible, surtout pour les vidéos. |
| D42 | Même voix, plusieurs versions | 29/12/2026 | En ajoutant un audio ou une partition, on choisit sa version : « Version 2 », « Version 3 »… autant qu’il en faut. |
| D43 | Listes sans réseau | 29/12/2026 | Favoris, playlists et événements se modifient sans réseau. Les changements attendent sur le téléphone et partent dans l’ordre. Les renvoyer ne crée pas de doublon. |
| D44 | Rappels d’événements | 29/12/2026 | La veille à 18 h et le jour même à 7 h, programmés par le téléphone lui-même, sans service extérieur. Réglages pour chacun, et une cloche par événement. |
| D45 | Nouveautés sans recharger | 29/12/2026 | L’application demande les nouveautés chaque minute quand elle est ouverte, et toutes les 20 secondes dans le navigateur. |
| D46 | Paroles pour tous | 29/12/2026 | Un dirigeant ou l’administrateur qui ajoute des paroles à un chant qui n’en a pas les donne à tous. Celles d’un choriste restent personnelles, et l’administrateur peut les donner à tous. |
| D47 | Chant en cours | 30/12/2026 | Il est marqué dans toutes les listes, et la liste se place sur lui. En quittant le lecteur, on retrouve la page du chant qu’on entend. Le lecteur mène à la page du chant et propose le téléchargement. |
| D48 | Dernier chant et file d’attente | 30/12/2026 | L’appareil retient le dernier chant, sa position et la suite. Il les retrouve à l’ouverture, en pause et sans rien charger. « Lire ensuite » et la file d’attente passent avant la suite de la liste. |
| D49 | Compter les écoutes | 30/12/2026 | Une écoute compte après 30 secondes entendues, ou la moitié d’un chant court. Elle reste sur l’appareil, séparée pour chaque compte, 180 jours au plus. Rien n’est envoyé. |
| D50 | Paroles qui suivent le chant | 30/12/2026 | Un dirigeant touche chaque phrase une fois pendant l’écoute. Tout le monde voit ensuite les paroles avancer. Remplacer l’audio efface ce réglage. |
| D51 | Lecteur plus discret | 30/12/2026 | Le téléchargement est une petite flèche près du titre, absente quand le chant est gardé. La barre du bas montre où en est le chant. |
| D52 | Ajouter un chant sans réseau | 30/12/2026 | Le chant et ses fichiers restent sur le téléphone, séparés pour chaque compte, et partent seuls quand la connexion revient, application ouverte. Renvoyer ne crée pas de doublon. Django vérifie les droits à l’envoi. Si un chant proche existe déjà, l’ajout attend une réponse : rien n’est fusionné seul. Les autres membres le voient une fois envoyé (O1). |
| D53 | Plusieurs réseaux pour le serveur d’essai | 30/12/2026 | L’application connaît les adresses du PC sur chaque réseau, les essaie ensemble et garde celle qui répond. Un réseau nouveau demande une nouvelle version. La mise en ligne (phase 7) supprimera cette limite. |
| D54 | Fin de la file et sortie du lecteur | 31/12/2026 | À la fin, la file reprend au premier chant. Trois choix : dans l’ordre, répéter le chant, aléatoire. Quitter le lecteur ouvre la page du chant ; « Retour » ramène à la page d’avant le lecteur. |
| D55 | Un site au lieu du Play Store | 31/12/2026 | Le site présente l’application, donne l’APK aux téléphones Android et ouvre la version web sous /app/. Sur iPhone et sur ordinateur, elle s’installe depuis le navigateur et garde les chants téléchargés pour les écouter sans Internet. L’ajout de chants et les partitions restent dans l’application Android. |
| D56 | Une disposition par taille d’écran | 31/12/2026 | Téléphone : onglets en bas. Tablette et ordinateur : menu à gauche, listes sur plusieurs colonnes, lecteur complet en bas de toutes les pages. Un téléphone couché garde ses onglets. |
| D57 | La voix du membre | 31/12/2026 | Demandée à l’inscription (Soprano, Alto, Ténor, Basse ou « Je ne sais pas »), modifiable dans le profil. Les membres déjà inscrits la donnent sur l’accueil. « Pour toi » propose six chants : ceux enregistrés pour cette voix d’abord, puis selon les favoris et les écoutes, puis les nouveaux, chacun avec sa raison. Le calcul se fait sur l’appareil. |
| D58 | Pastilles de notification | 31/12/2026 | Un nombre rouge sur l’onglet : nouveaux chants (Bibliothèque), événements partagés par d’autres (Playlists), ce qui attend une réponse et la nouvelle version (Accueil). Le nombre s’efface quand on ouvre l’onglet ; « Nouveau » reste sur le chant ou l’événement jusqu’à son ouverture, 14 jours au plus. Gardé sur l’appareil, séparé pour chaque compte. |
| D59 | Fiche complète avant de nommer un dirigeant | 31/12/2026 | Contre les fraudes : avant de répondre, on voit tout ce que la personne a déclaré, son téléphone, son e-mail et ses demandes passées. Seuls ceux qui peuvent répondre à cette demande y ont accès, et seulement tant qu’elle attend. Django le vérifie. La personne en est prévenue avant d’envoyer sa demande. |
| D60 | Fichiers en ligne : R2 privé, adresses temporaires | 31/12/2026 | Django vérifie le droit, puis donne une adresse qui n’ouvre qu’un fichier : 1 h pour un audio, 5 min pour une partition ou l’application. Les gros fichiers ne passent plus par Django, les petites images si. Signature faite avec Python seul, contrôlée avec les exemples d’Amazon. Sans réglage R2, tout reste sur le disque comme avant. |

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
