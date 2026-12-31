from django.conf import settings
from django.core.exceptions import ValidationError
from django.core.validators import RegexValidator
from django.db import models
from django.db.models import Exists, OuterRef, Q
from django.db.models.functions import Lower

from common.models import SyncedModel
from common.text import normalize
from media.models import MediaFile


class Category(SyncedModel):
    label = models.CharField("nom", max_length=60)
    position = models.PositiveSmallIntegerField("ordre", default=0)
    is_hidden = models.BooleanField("masquée", default=False)

    class Meta:
        verbose_name = "catégorie"
        ordering = ["position", "label"]
        constraints = [
            models.UniqueConstraint(
                Lower("label"),
                name="category_label_unique",
                violation_error_message="Cette catégorie existe déjà.",
            )
        ]

    def __str__(self):
        return self.label


class VoicePart(SyncedModel):
    """Une voix du chœur, ou une division : Soprano 1 est rattachée à Soprano."""

    code = models.CharField(
        max_length=4,
        unique=True,
        validators=[RegexValidator(r"^[A-Z0-9]+$", "Lettres majuscules et chiffres seulement.")],
        help_text="Court et unique, par exemple S1.",
    )
    label = models.CharField("nom", max_length=40)
    position = models.PositiveSmallIntegerField(
        "ordre", default=0, help_text="Soprano 10, Alto 20, Ténor 30, Basse 40."
    )
    parent = models.ForeignKey(
        "self",
        models.PROTECT,
        null=True,
        blank=True,
        related_name="divisions",
        verbose_name="division de",
        help_text="Vide pour une voix à part entière.",
    )

    class Meta:
        verbose_name = "voix"
        verbose_name_plural = "voix"
        ordering = ["position", "code"]
        constraints = [
            models.UniqueConstraint(
                Lower("label"),
                name="voice_label_unique",
                violation_error_message="Cette voix existe déjà.",
            )
        ]

    @property
    def family(self):
        """Code de la voix principale : S pour S1."""
        return self.parent.code if self.parent else self.code

    def clean(self):
        if self.code == "FULL":
            raise ValidationError({"code": "Ce code désigne déjà le chœur complet."})
        if self.parent and (
            self.parent_id == self.pk or self.parent.parent_id or self.divisions.exists()
        ):
            raise ValidationError({"parent": "Choisis une voix principale, sans autre niveau."})

    def __str__(self):
        return self.label


class WorkQuerySet(models.QuerySet):
    def published(self):
        """Une œuvre est visible dès qu'une de ses ressources est publiée."""
        return self.filter(
            Exists(Resource.objects.published().filter(version__work=OuterRef("pk")))
        )

    def search(self, text):
        """Chaque mot doit se trouver dans la fiche ou dans des paroles publiées."""
        queryset = self
        for word in normalize(text).split():
            lyrics = Resource.objects.published().filter(
                version__work=OuterRef("pk"), text_normalized__contains=word
            )
            queryset = queryset.filter(Q(search_text__contains=word) | Exists(lyrics))
        return queryset


class Work(SyncedModel):
    """Un chant. Ses versions, voix et fichiers sont rangés dessous."""

    title = models.CharField("titre", max_length=200)
    title_normalized = models.CharField(max_length=220, db_index=True, editable=False)
    author = models.CharField("auteur", max_length=120, blank=True)
    composer = models.CharField("compositeur", max_length=120, blank=True)
    description = models.TextField(max_length=2000, blank=True)
    category = models.ForeignKey(
        Category, models.PROTECT, null=True, blank=True, verbose_name="catégorie"
    )
    search_text = models.TextField(editable=False)
    cover = models.ForeignKey(
        MediaFile, models.PROTECT, null=True, editable=False, related_name="+", verbose_name="image"
    )
    # Faux : l'image vient de la partition, et suivra la partition.
    cover_chosen = models.BooleanField("image choisie", default=False, editable=False)

    objects = WorkQuerySet.as_manager()

    class Meta:
        verbose_name = "œuvre"
        ordering = ["title_normalized", "id"]

    def __str__(self):
        return self.title

    def save(self, *args, **kwargs):
        self.title_normalized = normalize(self.title)
        aliases = [] if self._state.adding else self.aliases.values_list("title", flat=True)
        self.search_text = normalize(" ".join([self.title, self.author, self.composer, *aliases]))
        if kwargs.get("update_fields") is not None:
            kwargs["update_fields"] = {*kwargs["update_fields"], "title_normalized", "search_text"}
        super().save(*args, **kwargs)


class WorkAlias(SyncedModel):
    work = models.ForeignKey(Work, models.CASCADE, related_name="aliases", verbose_name="œuvre")
    title = models.CharField("autre titre", max_length=200)

    class Meta:
        verbose_name = "autre titre"
        verbose_name_plural = "autres titres"

    def __str__(self):
        return self.title

    def save(self, *args, **kwargs):
        super().save(*args, **kwargs)
        self.work.save()

    def delete(self, *args, **kwargs):
        result = super().delete(*args, **kwargs)
        self.work.save()
        return result


class WorkVersion(SyncedModel):
    """Un arrangement : autre tonalité ou autre harmonisation. Jamais une voix."""

    work = models.ForeignKey(Work, models.PROTECT, related_name="versions", verbose_name="œuvre")
    label = models.CharField("nom", max_length=120, default="Arrangement original")
    is_original = models.BooleanField("version originale", default=False)
    key_signature = models.CharField("tonalité", max_length=30, blank=True)
    arranger = models.CharField("arrangeur", max_length=120, blank=True)

    class Meta:
        verbose_name = "version"
        ordering = ["-is_original", "label"]
        constraints = [
            models.UniqueConstraint(
                "work",
                Lower("label"),
                name="version_label_unique",
                violation_error_message="Cette version existe déjà pour ce chant.",
            ),
            models.UniqueConstraint(
                fields=["work"],
                condition=Q(is_original=True),
                name="version_one_original",
                violation_error_message="Ce chant a déjà une version originale.",
            ),
        ]

    def __str__(self):
        return f"{self.work} · {self.label}"


class Kind(models.TextChoices):
    AUDIO = "AUDIO", "Audio"
    SCORE = "SCORE", "Partition"
    LYRICS = "LYRICS", "Paroles"


class Scope(models.TextChoices):
    FULL = "FULL", "Complet"
    PART = "PART", "Une voix"


class Status(models.TextChoices):
    PROCESSING = "PROCESSING", "En traitement"
    PUBLISHED = "PUBLISHED", "Publié"
    TO_REVIEW = "TO_REVIEW", "À vérifier"
    HIDDEN = "HIDDEN", "Masqué"
    ARCHIVED = "ARCHIVED", "Archivé"


class ResourceQuerySet(models.QuerySet):
    def published(self):
        return self.filter(status=Status.PUBLISHED)

    def visible_to(self, user):
        """Les partitions sont réservées aux dirigeants et aux administrateurs."""
        if not user.is_authenticated:
            return self.published().exclude(kind=Kind.SCORE)
        if user.is_administrator:
            return self
        seen = self.filter(Q(status=Status.PUBLISHED) | Q(contributor=user))
        return seen if user.can_publish else seen.exclude(kind=Kind.SCORE)


class Resource(SyncedModel):
    """Un audio, une partition ou des paroles, pour une voix ou pour le chœur complet."""

    version = models.ForeignKey(WorkVersion, models.PROTECT, related_name="resources")
    kind = models.CharField("type", max_length=6, choices=Kind)
    scope = models.CharField("portée", max_length=4, choices=Scope, editable=False)
    voice = models.ForeignKey(VoicePart, models.PROTECT, null=True, blank=True, verbose_name="voix")
    label = models.CharField("nom", max_length=120, blank=True)
    performers = models.CharField("interprètes", max_length=200, blank=True)
    text = models.TextField("paroles", max_length=20_000, blank=True)
    text_normalized = models.TextField(blank=True, editable=False)
    language = models.CharField("langue", max_length=30, blank=True)
    translation = models.TextField("traduction", max_length=20_000, blank=True)
    translation_language = models.CharField("langue de la traduction", max_length=30, blank=True)
    # Pour un audio : quand chaque ligne des paroles est chantée. Vide, ou
    # {"lines": nombre de lignes, "at": [[millisecondes, numéro de ligne], …]}.
    cues = models.JSONField("paroles calées", default=dict, blank=True)
    sync_group_id = models.UUIDField("groupe de pistes synchronisées", null=True, blank=True)
    status = models.CharField(
        "statut", max_length=10, choices=Status, default=Status.PROCESSING, db_index=True
    )
    published_at = models.DateTimeField("publié le", null=True, blank=True)

    # Le contributeur tel qu'il était à la publication : une mutation ne réécrit pas l'histoire.
    contributor = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        models.PROTECT,
        related_name="resources",
        verbose_name="contributeur",
    )
    community = models.ForeignKey(
        "organizations.Community", models.PROTECT, null=True, verbose_name="communauté"
    )
    district = models.ForeignKey("organizations.District", models.PROTECT, null=True)
    ministry = models.ForeignKey(
        "organizations.Ministry", models.PROTECT, null=True, verbose_name="ministère"
    )

    objects = ResourceQuerySet.as_manager()

    class Meta:
        verbose_name = "ressource"
        ordering = ["kind", "voice__position", "created_at"]
        constraints = [
            models.CheckConstraint(
                condition=Q(scope="FULL", voice__isnull=True)
                | Q(scope="PART", voice__isnull=False),
                name="resource_scope_matches_voice",
            ),
            models.CheckConstraint(
                condition=(Q(kind="LYRICS", scope="FULL") & ~Q(text=""))
                | (~Q(kind="LYRICS") & Q(text="")),
                name="resource_text_only_for_lyrics",
            ),
            models.CheckConstraint(
                condition=Q(kind="LYRICS") | Q(translation="", translation_language=""),
                name="resource_translation_only_for_lyrics",
            ),
            models.UniqueConstraint(
                fields=["version"],
                condition=Q(kind="LYRICS", status="PUBLISHED"),
                name="resource_one_published_lyrics",
            ),
        ]

    def __str__(self):
        return f"{self.version} · {self.get_kind_display()} · {self.voice or 'Complet'}"

    def save(self, *args, **kwargs):
        self.scope = Scope.PART if self.voice_id else Scope.FULL
        self.text_normalized = normalize(self.text)
        if kwargs.get("update_fields") is not None:
            kwargs["update_fields"] = {*kwargs["update_fields"], "scope", "text_normalized"}
        super().save(*args, **kwargs)


class ResourceFile(SyncedModel):
    """Page d'une ressource. Un audio en a une seule, une partition une par feuille."""

    resource = models.ForeignKey(Resource, models.CASCADE, related_name="files")
    media = models.ForeignKey(MediaFile, models.PROTECT, related_name="uses")
    page_no = models.PositiveSmallIntegerField(default=1)

    class Meta:
        ordering = ["page_no"]
        constraints = [
            models.UniqueConstraint(fields=["resource", "page_no"], name="resource_page_unique")
        ]

    def __str__(self):
        return f"{self.resource} p. {self.page_no}"


class CatalogueState(models.Model):
    """Une seule ligne : le dernier numéro de changement donné."""

    id = models.PositiveSmallIntegerField(primary_key=True, default=1)
    seq = models.PositiveBigIntegerField(default=0)

    def __str__(self):
        return f"Changement {self.seq}"


class WorkChange(models.Model):
    """Dernier changement de chaque chant. Le téléphone demande « après le numéro N ».

    Sans clé étrangère : la ligne survit au chant, pour annoncer son retrait.
    """

    work_id = models.UUIDField(primary_key=True)
    seq = models.PositiveBigIntegerField(unique=True)

    def __str__(self):
        return f"{self.seq} · {self.work_id}"
