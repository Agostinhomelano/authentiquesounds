# Diagrammes UML

Les noms anglais sont ceux des tables et des classes. Les textes affichés restent en français.

## 1. Classes : bibliothèque musicale

```mermaid
classDiagram
    direction TB
    class Work {
        +UUID id
        +string title
        +string title_normalized
        +string author
        +string composer
        +WorkStatus status
    }
    class WorkAlias {
        +string title
    }
    class Category {
        +string label
        +int position
    }
    class WorkVersion {
        +UUID id
        +string label
        +bool is_original
        +string key_signature
        +string arranger
    }
    class VoicePart {
        +string code
        +string label
        +int position
    }
    class Resource {
        +UUID id
        +Kind kind
        +Scope scope
        +string text
        +string language
        +ResourceStatus status
        +UUID sync_group_id
        +datetime published_at
    }
    class ResourceFile {
        +int page_no
    }
    class MediaFile {
        +string sha256
        +string mime
        +int size
        +int duration_ms
        +int page_count
    }
    class MediaRendition {
        +string profile
        +string sha256
    }
    Category "0..1" --> "*" Work
    Work "1" *-- "*" WorkAlias
    Work "1" *-- "1..*" WorkVersion
    WorkVersion "1" *-- "*" Resource
    VoicePart "0..1" --> "*" Resource
    Resource "1" *-- "*" ResourceFile
    MediaFile "1" --> "*" ResourceFile
    MediaFile "1" *-- "*" MediaRendition
```

Règles : `kind` vaut SCORE, AUDIO ou LYRICS. Des paroles (LYRICS) ont un texte, `scope` FULL et aucun fichier. Une partition ou un audio a au moins un fichier et aucun texte. `scope` vaut FULL (aucune voix) ou PART (une voix obligatoire). `sha256` est unique dans `MediaFile`.

## 2. Classes : comptes et organisation

```mermaid
classDiagram
    direction LR
    class User {
        +UUID id
        +string email
        +datetime email_verified_at
        +string phone
        +string nom
        +string postnom
        +string prenom
        +Sex sex
        +Role role
        +VoicePart preferred_voice
        +bool is_active
    }
    class EmailCode {
        +string code_hash
        +Purpose purpose
        +datetime expires_at
        +int attempts
    }
    class RoleChange {
        +Role old_role
        +Role new_role
        +string reason
    }
    class Ministry {
        +string label
        +int position
    }
    class ApostolicField {
        +string name
    }
    class District {
        +string name
    }
    class Flock {
        +string name
    }
    class Community {
        +string name
    }
    ApostolicField "1" *-- "*" District
    District "1" *-- "*" Flock
    District "1" *-- "*" Community
    Flock "0..1" --> "*" Community
    Community "1" --> "*" User
    Ministry "0..1" --> "*" User
    User "1" *-- "*" EmailCode
    User "1" *-- "*" RoleChange
```

Règles : si `sex = F`, `ministry` est vide, contrôle en base et dans l'API. La bergerie (`Flock`) d'une communauté appartient au même district. Le code e-mail n'est jamais stocké en clair.

## 3. Classes : usage et contributions

```mermaid
classDiagram
    direction LR
    class User
    class Work
    class Resource
    class Favorite
    class Playlist {
        +string title
        +bool is_public
    }
    class PlaylistItem {
        +WorkVersion version
        +VoicePart voice
        +string position
    }
    class PlayEvent {
        +datetime started_at
        +int last_position_ms
    }
    class Contribution {
        +UUID idempotency_key
        +json checks
    }
    class DuplicateCandidate {
        +float score
        +json reasons
        +Decision decision
    }
    class Report {
        +string reason
        +datetime resolved_at
    }
    User "1" --> "*" Favorite
    Work "1" --> "*" Favorite
    User "1" --> "*" Playlist
    Playlist "1" *-- "*" PlaylistItem
    Work "1" --> "*" PlaylistItem
    User "1" --> "*" PlayEvent
    Resource "1" --> "*" PlayEvent
    User "1" --> "*" Contribution
    Contribution "1" --> "1" Resource
    Resource "2" --> "*" DuplicateCandidate
    Resource "1" --> "*" Report
```

## 4. États d'une ressource

```mermaid
stateDiagram-v2
    state "En traitement" as Traitement
    state "Publié" as Publie
    state "À vérifier" as Verifier
    state "Masqué" as Masque
    state "Archivé" as Archive
    [*] --> Traitement : envoi complet
    Traitement --> Publie : contrôles réussis
    Traitement --> Verifier : correspondance incertaine
    Traitement --> [*] : fichier refusé
    Verifier --> Publie : décision prise
    Verifier --> Masque : refus
    Publie --> Verifier : signalement retenu
    Publie --> Masque : administrateur
    Masque --> Publie : rétabli
    Publie --> Archive : retirée du répertoire
    Masque --> Archive
    Archive --> Publie : restaurée
```

## 5. Séquence : inscription

```mermaid
sequenceDiagram
    actor V as Visiteur
    participant App as Application
    participant API as API Cloud
    participant M as Service e-mail
    V->>App: Remplit le formulaire
    Note over App: Sexe F : ministère caché et vidé
    App->>API: POST /auth/register
    API->>API: Vérifie communauté, sexe et ministère
    API->>API: Crée un CHORISTE inactif
    API->>M: Code à 6 chiffres
    API-->>App: 202 Code envoyé
    M-->>V: E-mail
    V->>App: Saisit le code
    App->>API: POST /auth/verify-email
    alt Code valide
        API-->>App: Jetons d'accès et de renouvellement
        App-->>V: Accueil
    else Code faux ou expiré
        API-->>App: 400 Code invalide
        App-->>V: Proposer un nouvel envoi
    end
```

## 6. Séquence : publication

```mermaid
sequenceDiagram
    actor D as Dirigeant
    participant App as Application
    participant API as API Django
    participant T as Tâche de fond
    participant S as Stockage
    D->>App: Chant, version, voix, fichier
    App->>App: Calcule SHA-256
    App->>API: Annonce l'envoi (empreinte, clé unique)
    API->>API: Vérifie le rôle DIRIGEANT
    alt Fichier déjà connu
        API-->>App: Envoi inutile
    else Fichier nouveau
        API-->>App: Adresse d'envoi
        App->>S: Envoi par morceaux, reprise possible
    end
    App->>API: Finalise
    API->>T: Contrôler la ressource
    API-->>App: En traitement
    T->>S: Relit le fichier, vérifie empreinte et type
    T->>T: Cherche titres proches, même version, même voix
    alt Aucun doute
        T->>API: Publié
    else Correspondance incertaine
        T->>API: À vérifier et candidat doublon
    end
    App->>API: Consulte le statut
    API-->>D: Publié, ou choix à faire
```

## 7. Séquence : écoute et choix de la source

```mermaid
sequenceDiagram
    actor C as Choriste
    participant E as Écran
    participant L as Lecteur global
    participant B as Base locale
    participant R as Serveur local ou Cloud
    C->>E: Choisit Alto
    E->>L: Lire (version, alto)
    L->>B: Fichier téléchargé et vérifié ?
    alt Oui
        B-->>L: Chemin local
    else Non, réseau présent
        L->>R: Adresse de lecture temporaire
        R-->>L: Flux audio
    else Non, hors ligne
        L-->>E: Voix non téléchargée
    end
    L-->>E: État de lecture diffusé à tous les écrans
    L->>B: Enregistre la position
```

## 8. Séquence : synchronisation

```mermaid
sequenceDiagram
    participant App as Application
    participant B as SQLite
    participant L as Serveur local
    participant C as Cloud
    App->>B: Action et opération, même transaction
    Note over App,B: L'écran est déjà à jour
    alt Au temple
        App->>L: Envoie les opérations en attente
        L->>L: File durable
        L->>C: Relaie
        C-->>L: Accepté, déjà reçu ou conflit
        L-->>App: Résultat
    else À distance
        App->>C: Envoie les opérations en attente
        C-->>App: Accepté, déjà reçu ou conflit
    end
    App->>B: Retire les opérations confirmées
    App->>C: Changements depuis seq N (ou via le serveur local)
    C-->>App: Changements et marques de suppression
    App->>B: Applique dans l'ordre, enregistre le nouveau seq
```

## 9. Déploiement

```mermaid
flowchart TB
    subgraph Tel[Téléphone Android]
        F[Application Flutter]
        Q[(SQLite)]
        FF[/Fichiers téléchargés/]
        F --- Q
        F --- FF
    end
    subgraph Temple[Serveur local du temple]
        N1[Nginx, HTTPS]
        DJ1[Django, mode relais]
        PG1[(PostgreSQL, copie)]
        D1[/Disque, cache/]
        N1 --> DJ1 --> PG1
        N1 --> D1
    end
    subgraph Cloud[Serveur Cloud, autorité]
        N2[Nginx, HTTPS]
        DJ2[Django et API]
        CE[Celery et Redis]
        PG2[(PostgreSQL)]
        O[/Stockage objet/]
        N2 --> DJ2 --> PG2
        DJ2 --> CE --> O
    end
    Mail[Service e-mail SMTP]
    F -->|Wi-Fi du temple| N1
    F -->|Internet| N2
    DJ1 <-->|Réplication contrôlée| N2
    CE --> Mail
```
