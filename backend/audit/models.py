from django.conf import settings
from django.db import models

from common.models import uuid7


class AuditLog(models.Model):
    """Journal des décisions : on ajoute, on ne modifie jamais."""

    id = models.UUIDField(primary_key=True, default=uuid7, editable=False)
    actor = models.ForeignKey(
        settings.AUTH_USER_MODEL, models.PROTECT, related_name="+", verbose_name="auteur"
    )
    action = models.CharField(max_length=60)
    object_type = models.CharField("objet", max_length=40)
    object_id = models.UUIDField("identifiant")
    before = models.JSONField("avant", default=dict)
    after = models.JSONField("après", default=dict)
    created_at = models.DateTimeField("date", auto_now_add=True)

    class Meta:
        verbose_name = "entrée du journal"
        verbose_name_plural = "journal d'activité"
        ordering = ["-created_at"]

    def __str__(self):
        return f"{self.action} {self.object_type}"


def record(actor, action, obj, before=None, after=None):
    AuditLog.objects.create(
        actor=actor,
        action=action,
        object_type=obj._meta.model_name,
        object_id=obj.pk,
        before=before or {},
        after=after or {},
    )
