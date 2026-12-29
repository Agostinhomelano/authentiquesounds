from django.conf import settings
from django.db import models

from common.models import SyncedModel, uuid7
from library.models import Resource, Work, WorkVersion


class Contribution(models.Model):
    """Un envoi. La clé unique vient du téléphone : renvoyer ne crée jamais de copie."""

    id = models.UUIDField(primary_key=True, default=uuid7, editable=False)
    author = models.ForeignKey(settings.AUTH_USER_MODEL, models.PROTECT, related_name="+")
    idempotency_key = models.UUIDField()
    resource = models.OneToOneField(Resource, models.PROTECT, related_name="contribution")
    checks = models.JSONField(default=dict)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["author", "idempotency_key"], name="contribution_sent_once"
            )
        ]

    def __str__(self):
        return f"{self.resource}"


class Decision(models.TextChoices):
    PENDING = "PENDING", "À décider"
    DISTINCT = "DISTINCT", "Deux contenus distincts"
    ATTACHED = "ATTACHED", "Rattaché à l'œuvre existante"
    NEW_VERSION = "NEW_VERSION", "Nouvelle version de l'œuvre existante"


class DuplicateCandidate(SyncedModel):
    """Un rapprochement à trancher par une personne. Le score n'efface et ne fusionne rien."""

    resource = models.ForeignKey(Resource, models.PROTECT, related_name="duplicates")
    matched_work = models.ForeignKey(
        Work, models.PROTECT, related_name="+", verbose_name="œuvre proche"
    )
    matched_resource = models.ForeignKey(
        Resource, models.PROTECT, null=True, related_name="+", verbose_name="ressource proche"
    )
    score = models.FloatField()
    reasons = models.JSONField("raisons", default=list)
    decision = models.CharField(
        "décision", max_length=11, choices=Decision, default=Decision.PENDING
    )
    decided_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, models.PROTECT, null=True, related_name="+"
    )
    decided_at = models.DateTimeField(null=True)
    previous_version = models.ForeignKey(
        WorkVersion, models.PROTECT, null=True, related_name="+", editable=False
    )

    class Meta:
        verbose_name = "doublon possible"
        verbose_name_plural = "doublons possibles"
        ordering = ["-score", "-created_at"]

    def __str__(self):
        return f"{self.resource} ≈ {self.matched_work}"


class Report(SyncedModel):
    resource = models.ForeignKey(Resource, models.PROTECT, related_name="reports")
    reporter = models.ForeignKey(settings.AUTH_USER_MODEL, models.PROTECT, related_name="+")
    reason = models.CharField("motif", max_length=300)
    resolved_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, models.PROTECT, null=True, related_name="+"
    )
    resolved_at = models.DateTimeField(null=True)

    class Meta:
        verbose_name = "signalement"
        ordering = ["-created_at"]
        constraints = [
            models.UniqueConstraint(
                fields=["resource", "reporter"],
                condition=models.Q(resolved_at__isnull=True),
                name="report_once_while_open",
            )
        ]

    def __str__(self):
        return f"{self.resource} : {self.reason}"


class LyricsCopy(SyncedModel):
    """Les paroles d'un membre, pour lui seul : corrigées, ou ajoutées si le chant n'en a pas."""

    version = models.ForeignKey(WorkVersion, models.CASCADE, related_name="lyrics_copies")
    member = models.ForeignKey(settings.AUTH_USER_MODEL, models.CASCADE, related_name="+")
    text = models.TextField("paroles", max_length=20_000)
    translation = models.TextField("traduction", max_length=20_000, blank=True)

    class Meta:
        verbose_name = "paroles personnelles"
        verbose_name_plural = "paroles personnelles"
        constraints = [
            models.UniqueConstraint(fields=["version", "member"], name="lyrics_copy_once")
        ]

    def __str__(self):
        return f"{self.version} · {self.member}"
