from django.conf import settings
from django.contrib.auth.base_user import AbstractBaseUser, BaseUserManager
from django.core.exceptions import ValidationError
from django.core.validators import RegexValidator
from django.db import models
from django.db.models import Q
from django.utils import timezone

from common.models import SyncedModel, uuid7
from media.models import MediaFile
from organizations.models import Community, Ministry


class Role(models.TextChoices):
    CHORISTE = "CHORISTE", "Choriste"
    DIRIGEANT = "DIRIGEANT", "Dirigeant"
    SOUS_ADMIN = "SOUS_ADMIN", "Sous-administrateur"
    ADMIN = "ADMIN", "Administrateur"


ADMINS = (Role.ADMIN, Role.SOUS_ADMIN)


class Level(models.TextChoices):
    """Ce qu'un dirigeant dirige. Il répond aux demandes venues de là."""

    COMMUNITY = "COMMUNITY", "Communauté"
    FLOCK = "FLOCK", "Bergerie"
    DISTRICT = "DISTRICT", "District"


class Sex(models.TextChoices):
    F = "F", "Femme"
    M = "M", "Homme"


class Voice(models.TextChoices):
    """Les quatre voix de base, comme dans la bibliothèque."""

    S = "S", "Soprano"
    A = "A", "Alto"
    T = "T", "Ténor"
    B = "B", "Basse"
    UNKNOWN = "X", "Ne sait pas encore"


def normalize_phone(value: str) -> str:
    """« 0810 555 014 » et « +243 810 555 014 » deviennent « +243810555014 »."""
    value = "".join(c for c in value if c not in " .-()")
    if value.startswith("00"):
        return f"+{value[2:]}"
    if value.startswith("0") and len(value) == 10:
        return f"+243{value[1:]}"
    return value


class UserManager(BaseUserManager):
    def create_user(self, email, password=None, **fields):
        user = self.model(email=email, **fields)
        user.set_password(password)
        user.save(using=self._db)
        return user

    def create_superuser(self, email, password=None, **fields):
        """Premier administrateur, créé en ligne de commande sur le serveur."""
        fields.update(role=Role.ADMIN, email_verified_at=timezone.now())
        return self.create_user(email, password, **fields)

    def get_by_natural_key(self, email):
        return self.get(email=email.strip().lower())


class User(AbstractBaseUser, SyncedModel):
    email = models.EmailField("e-mail", unique=True)
    email_verified_at = models.DateTimeField("e-mail vérifié le", null=True, blank=True)
    phone = models.CharField(
        "téléphone",
        max_length=16,
        blank=True,
        validators=[RegexValidator(r"^\+\d{8,15}$", "Numéro invalide. Exemple : +243810555014.")],
    )
    nom = models.CharField(max_length=80)
    postnom = models.CharField(max_length=80, blank=True)
    prenom = models.CharField("prénom", max_length=80)
    sex = models.CharField("sexe", max_length=1, choices=Sex)
    community = models.ForeignKey(
        Community,
        models.PROTECT,
        related_name="members",
        null=True,
        blank=True,
        verbose_name="communauté",
    )
    ministry = models.ForeignKey(
        Ministry,
        models.PROTECT,
        related_name="members",
        null=True,
        blank=True,
        verbose_name="ministère",
        help_text="Vide : aucun ministère. Toujours vide pour une femme.",
    )
    voice = models.CharField(
        "voix",
        max_length=1,
        choices=Voice,
        blank=True,
        default="",
        help_text="Sert à proposer des chants. Vide : jamais demandée.",
    )
    role = models.CharField("rôle", max_length=10, choices=Role, default=Role.CHORISTE)
    level = models.CharField(
        "niveau", max_length=9, choices=Level, blank=True, help_text="Pour un dirigeant seulement."
    )
    # Fixée avec le rôle : changer sa communauté dans son profil ne donne aucun droit ailleurs.
    led_community = models.ForeignKey(
        Community,
        models.PROTECT,
        related_name="leaders",
        null=True,
        editable=False,
        verbose_name="communauté dirigée",
    )
    photo = models.ForeignKey(
        MediaFile, models.PROTECT, related_name="portraits", null=True, editable=False
    )
    is_active = models.BooleanField(
        "actif", default=True, help_text="Décocher pour bloquer le compte."
    )
    failed_logins = models.PositiveSmallIntegerField(default=0, editable=False)
    locked_until = models.DateTimeField(null=True, editable=False)

    USERNAME_FIELD = "email"
    REQUIRED_FIELDS = ["nom", "prenom", "sex"]
    objects = UserManager()

    class Meta:
        verbose_name = "membre"
        ordering = ["nom", "prenom"]
        constraints = [
            models.CheckConstraint(
                condition=~Q(sex="F") | Q(ministry__isnull=True),
                name="user_ministry_only_if_male",
                violation_error_message="Un ministère n'est possible que pour un homme.",
            )
        ]

    def __str__(self):
        return f"{self.prenom} {self.nom}".strip()

    def save(self, *args, **kwargs):
        self.email = self.email.strip().lower()
        super().save(*args, **kwargs)

    def clean(self):
        super().clean()
        if self.sex == Sex.F and self.ministry_id:
            raise ValidationError({"ministry": "Un ministère n'est possible que pour un homme."})

    @property
    def is_administrator(self):
        """Administrateur ou sous-administrateur : mêmes droits sur les chants et les membres."""
        return self.is_active and self.role in ADMINS

    @property
    def is_main_administrator(self):
        """Lui seul nomme ou retire un administrateur."""
        return self.is_active and self.role == Role.ADMIN

    @property
    def can_publish(self):
        return self.is_active and self.role in (Role.DIRIGEANT, *ADMINS)

    @property
    def leads(self):
        """Nom de la structure dirigée, ou rien."""
        place = self.led_community
        if self.role != Role.DIRIGEANT or place is None:
            return None
        return {Level.FLOCK: place.flock, Level.DISTRICT: place.district}.get(self.level, place)

    @property
    def photo_url(self):
        """Change avec la photo. Réservée aux membres connectés."""
        if self.photo is None:
            return None
        return f"/api/v1/users/{self.pk}/photo/?v={self.photo.sha256[:12]}"

    # L'administration Django s'ouvre avec le rôle : une seule source de vérité.
    @property
    def is_staff(self):
        return self.is_main_administrator

    def has_perm(self, perm, obj=None):
        return self.is_main_administrator

    def has_perms(self, perms, obj=None):
        return self.is_main_administrator

    def has_module_perms(self, app_label):
        return self.is_main_administrator


class RoleChange(models.Model):
    """Journal des rôles : on ajoute, on ne modifie jamais."""

    id = models.UUIDField(primary_key=True, default=uuid7, editable=False)
    user = models.ForeignKey(
        settings.AUTH_USER_MODEL, models.PROTECT, related_name="role_changes", verbose_name="membre"
    )
    old_role = models.CharField("ancien rôle", max_length=10, choices=Role)
    new_role = models.CharField("nouveau rôle", max_length=10, choices=Role)
    level = models.CharField("niveau", max_length=9, choices=Level, blank=True)
    reason = models.CharField("motif", max_length=300)
    changed_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, models.PROTECT, related_name="+", verbose_name="décidé par"
    )
    created_at = models.DateTimeField("date", auto_now_add=True)

    class Meta:
        verbose_name = "changement de rôle"
        verbose_name_plural = "changements de rôle"
        ordering = ["-created_at"]

    def __str__(self):
        return f"{self.user} : {self.old_role} → {self.new_role}"


class LeaderRequest(SyncedModel):
    """Un choriste demande à être dirigeant. Un seul accord suffit."""

    class Status(models.TextChoices):
        PENDING = "PENDING", "En attente"
        ACCEPTED = "ACCEPTED", "Acceptée"
        REFUSED = "REFUSED", "Refusée"
        CANCELLED = "CANCELLED", "Annulée"

    user = models.ForeignKey(User, models.PROTECT, related_name="leader_requests")
    message = models.CharField(max_length=300, blank=True)
    status = models.CharField("statut", max_length=9, choices=Status, default=Status.PENDING)
    # Rempli avec la réponse : jusque-là, c'est la communauté actuelle du membre qui compte.
    community = models.ForeignKey(Community, models.PROTECT, related_name="+", null=True)
    decided_by = models.ForeignKey(User, models.PROTECT, related_name="+", null=True)
    decided_at = models.DateTimeField(null=True)
    reason = models.CharField("motif", max_length=300, blank=True)

    class Meta:
        verbose_name = "demande de dirigeant"
        verbose_name_plural = "demandes de dirigeant"
        ordering = ["created_at", "id"]
        constraints = [
            models.UniqueConstraint(
                fields=["user"], condition=Q(status="PENDING"), name="leader_request_once"
            )
        ]

    def __str__(self):
        return f"{self.user} : {self.get_status_display()}"


class EmailCode(models.Model):
    """Code à 6 chiffres envoyé par e-mail.

    `user` est vide quand l'adresse ne correspond à aucun compte concerné. La ligne existe
    quand même, pour que l'API réponde pareil et ne révèle pas qui possède un compte.
    """

    class Purpose(models.TextChoices):
        VERIFY = "VERIFY", "Vérifier l'e-mail"
        RESET = "RESET", "Nouveau mot de passe"

    id = models.UUIDField(primary_key=True, default=uuid7, editable=False)
    email = models.EmailField(db_index=True)
    user = models.ForeignKey(settings.AUTH_USER_MODEL, models.CASCADE, null=True)
    purpose = models.CharField(max_length=6, choices=Purpose)
    code_hash = models.CharField(max_length=64)
    attempts = models.PositiveSmallIntegerField(default=0)
    created_at = models.DateTimeField(default=timezone.now)
    expires_at = models.DateTimeField()

    def __str__(self):
        return f"{self.purpose} {self.id}"
