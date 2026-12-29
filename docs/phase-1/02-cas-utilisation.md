# Cas d'utilisation

Chaque rôle hérite des droits du précédent. Le serveur vérifie tous les droits ; Flutter ne fait que masquer ce qui n'est pas permis.

## Vue d'ensemble

```mermaid
flowchart LR
    V([Visiteur])
    C([Choriste])
    D([Dirigeant])
    A([Administrateur])

    subgraph S[Authentic Sounds]
        U1(Rechercher et parcourir)
        U2(Écouter une voix)
        U3(Lire une partition)
        U15(Lire les paroles)
        U4(Créer un compte)
        U5(Télécharger pour le hors ligne)
        U6(Gérer favoris et playlists)
        U7(Signaler une ressource)
        U8(Publier une ressource)
        U9(Confirmer une correspondance)
        U10(Modifier ses publications)
        U11(Attribuer ou retirer un rôle)
        U12(Modérer et trancher les doublons)
        U13(Gérer structures, ministères, catégories)
        U14(Suivre journaux et serveurs)
    end

    V --- U1 & U2 & U3 & U15 & U4
    C --- U5 & U6 & U7
    D --- U8 & U9 & U10
    A --- U11 & U12 & U13 & U14
    C -. hérite .-> V
    D -. hérite .-> C
    A -. hérite .-> D
```

## Matrice des permissions

| Action | Visiteur | Choriste | Dirigeant | Administrateur |
|---|:-:|:-:|:-:|:-:|
| Parcourir, écouter, lire | oui | oui | oui | oui |
| Télécharger | non | oui | oui | oui |
| Favoris, playlists, historique synchronisés | non | oui | oui | oui |
| Signaler une ressource | non | oui | oui | oui |
| Publier une ressource | non | non | oui | oui |
| Modifier une publication | non | non | les siennes | toutes |
| Attribuer un rôle | non | non | non | oui |
| Masquer, archiver, rattacher | non | non | non | oui |
| Gérer les structures et les listes | non | non | non | oui |
| Lire les journaux | non | non | non | oui |

## CU-01 Créer un compte

**Acteur :** visiteur. **Écrans :** 4, 4b. **Condition :** Internet disponible.

1. Le visiteur saisit nom, postnom, prénom et sexe.
2. Si le sexe est « M », le champ ministère apparaît, réglé sur « Aucun ministère ». Si le sexe est « F », il reste caché.
3. Il choisit champ, district, bergerie (facultative) et communauté. Chaque liste dépend du choix précédent.
4. Il saisit e-mail, téléphone et mot de passe.
5. Le serveur crée un compte inactif au rôle CHORISTE et envoie un code à 6 chiffres.
6. Le visiteur saisit le code. Le compte devient actif et la session s'ouvre.

**Autres cas**

- Passage de « M » à « F » : le ministère déjà choisi est effacé.
- E-mail déjà utilisé : la réponse à l'écran est la même, pour ne pas révéler qui possède un compte. Le propriétaire reçoit un message.
- Code faux 5 fois ou expiré après 10 minutes : un nouveau code est nécessaire.
- Un rôle envoyé dans la requête est ignoré.

## CU-02 Se connecter et retrouver son mot de passe

**Acteur :** choriste. **Écrans :** 3, 4b.

1. L'utilisateur saisit son e-mail et son mot de passe.
2. Le serveur renvoie un jeton d'accès court et un jeton de renouvellement.
3. L'application garde ces jetons dans le stockage chiffré d'Android.

**Autres cas**

- Mot de passe oublié : un code par e-mail permet d'en choisir un nouveau, et les autres sessions sont fermées.
- 5 échecs : le compte est bloqué 15 minutes et l'événement est journalisé.
- Hors ligne avec une session existante : la bibliothèque téléchargée reste accessible.

## CU-03 Écouter sa voix

**Acteur :** visiteur. **Écrans :** 8, 9, 9b, 11.

1. L'utilisateur ouvre un chant et choisit une version.
2. L'application propose les voix qui ont un audio. Sa voix préférée est choisie si elle existe.
3. Elle lit le fichier local s'il est téléchargé, sinon le serveur local, sinon le Cloud.
4. La lecture continue écran éteint et pendant la navigation.

**Autres cas**

- Voix sans audio : le lecteur ne la montre pas (décision D15).
- Changement de voix pendant l'écoute : la nouvelle piste démarre au début. Garder la même position n'est permis que pour des pistes vérifiées comme synchronisées.
- Appel entrant ou casque débranché : pause automatique.

## CU-04 Lire une partition

**Acteur :** visiteur. **Écran :** 10.

1. L'application n'affiche que les partitions existantes : complète ou par voix.
2. L'utilisateur zoome, change de page, ajuste à la largeur ou passe en plein écran.
3. L'audio associé reste contrôlable en bas de l'écran.

## CU-04b Lire les paroles

**Acteur :** visiteur. **Écran :** 10b.

1. L'utilisateur ouvre les paroles depuis la fiche du chant, le lecteur audio ou la partition.
2. Les couplets et le refrain s'affichent en grand. La taille du texte est réglable.
3. Si un audio est en cours, il continue.

**Autres cas**

- Chant sans audio ni partition : les paroles s'ouvrent directement.
- Chant sans paroles : l'onglet n'apparaît pas.
- Hors ligne : les paroles d'un chant déjà synchronisé restent lisibles.

## CU-05 Télécharger et utiliser hors ligne

**Acteur :** choriste. **Écran :** 14.

1. Le choriste télécharge un chant, une voix ou une playlist.
2. Les fichiers arrivent dans un emplacement temporaire et reprennent après une coupure.
3. L'empreinte SHA-256 est comparée. Le chant devient disponible hors ligne seulement si elle est correcte.

**Autres cas**

- Espace insuffisant ou limite atteinte : le téléchargement ne démarre pas, avec un message clair.
- Réglage « Wi-Fi uniquement » activé (éteint au départ) : le téléchargement attend le Wi-Fi.
- Ressource masquée plus tard par un administrateur : elle est retirée à la prochaine synchronisation.

## CU-06 Publier une ressource

**Acteur :** dirigeant. **Écrans :** 19 à 27, 22b.

1. Il choisit une œuvre existante ou en crée une.
2. Il choisit la version, puis la voix ou « Complet ».
3. Il ajoute une partition, un audio, des paroles ou plusieurs à la fois. Pour des paroles seules, il ne choisit pas de voix.
4. Le serveur contrôle le fichier ou le texte, calcule son empreinte et cherche les correspondances.
5. Sans doute, la ressource passe à « Publié ».

**Autres cas**

- Fichier strictement identique sur la même version et la même voix : la publication est refusée avec un lien vers l'existant.
- Fichier identique ailleurs : il n'est pas stocké deux fois, et l'auteur confirme le rattachement.
- Titre proche : le dirigeant choisit entre rattacher, créer une version ou créer une œuvre. S'il hésite, le statut est « À vérifier ».
- Coupure pendant l'envoi : il reprend. Rien d'incomplet n'est publié.

## CU-07 Trancher un doublon

**Acteur :** administrateur. **Écran :** 33.

1. Il compare les deux ressources et les raisons du rapprochement.
2. Il rattache, crée une version ou confirme deux chants distincts.
3. La décision est journalisée et réversible pendant 30 jours.

## CU-08 Attribuer un rôle

**Acteur :** administrateur. **Écran :** 30.

1. Il ouvre la fiche d'un membre, choisit un rôle et indique un motif.
2. Le serveur enregistre l'ancien rôle, le nouveau, l'auteur et le motif.

**Autres cas**

- Retirer le rôle du dernier administrateur est refusé.
- Un dirigeant rétrogradé garde son nom sur ses publications passées.
