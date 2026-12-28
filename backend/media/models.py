from django.db import models

from common.models import SyncedModel


class MediaFile(SyncedModel):
    """Un fichier physique, rangé par son empreinte : le même contenu n'est stocké qu'une fois."""

    sha256 = models.CharField("empreinte SHA-256", max_length=64, unique=True, editable=False)
    mime = models.CharField("type", max_length=40)
    size = models.PositiveBigIntegerField("taille")
    duration_ms = models.PositiveIntegerField("durée (ms)", null=True)
    page_count = models.PositiveIntegerField("pages", null=True)
    storage_key = models.CharField(max_length=120)

    class Meta:
        verbose_name = "fichier"

    def __str__(self):
        return f"{self.mime} {self.sha256[:12]}"
