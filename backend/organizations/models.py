from django.core.exceptions import ValidationError
from django.db import models
from django.db.models.functions import Lower

from common.models import SyncedModel


class Structure(SyncedModel):
    """Une structure ne se supprime pas : elle s'archive, et son passé reste lisible."""

    name = models.CharField("nom", max_length=120)
    is_archived = models.BooleanField("archivé", default=False)

    class Meta:
        abstract = True
        ordering = ["name"]

    def __str__(self):
        return self.name


class ApostolicField(Structure):
    class Meta(Structure.Meta):
        verbose_name = "champ apostolique"
        verbose_name_plural = "champs apostoliques"
        constraints = [
            models.UniqueConstraint(
                Lower("name"),
                name="field_name_unique",
                violation_error_message="Ce champ apostolique existe déjà.",
            )
        ]


class District(Structure):
    field = models.ForeignKey(
        ApostolicField, models.PROTECT, related_name="districts", verbose_name="champ apostolique"
    )

    class Meta(Structure.Meta):
        constraints = [
            models.UniqueConstraint(
                "field",
                Lower("name"),
                name="district_name_unique",
                violation_error_message="Ce district existe déjà dans ce champ.",
            )
        ]


class Flock(Structure):
    district = models.ForeignKey(District, models.PROTECT, related_name="flocks")

    class Meta(Structure.Meta):
        verbose_name = "bergerie"
        constraints = [
            models.UniqueConstraint(
                "district",
                Lower("name"),
                name="flock_name_unique",
                violation_error_message="Cette bergerie existe déjà dans ce district.",
            )
        ]

    def clean(self):
        super().clean()
        if self.communities.exclude(district_id=self.district_id).exists():
            raise ValidationError(
                {"district": "Des communautés de cette bergerie sont dans un autre district."}
            )


class Community(Structure):
    district = models.ForeignKey(District, models.PROTECT, related_name="communities")
    flock = models.ForeignKey(
        Flock,
        models.PROTECT,
        related_name="communities",
        null=True,
        blank=True,
        verbose_name="bergerie",
    )

    class Meta(Structure.Meta):
        verbose_name = "communauté"
        constraints = [
            models.UniqueConstraint(
                "district",
                Lower("name"),
                name="community_name_unique",
                violation_error_message="Cette communauté existe déjà dans ce district.",
            )
        ]

    def clean(self):
        super().clean()
        if self.flock_id and self.flock.district_id != self.district_id:
            raise ValidationError({"flock": "Cette bergerie appartient à un autre district."})


class Ministry(SyncedModel):
    label = models.CharField("nom", max_length=80)
    position = models.PositiveSmallIntegerField("ordre", default=0)
    is_archived = models.BooleanField("archivé", default=False)

    class Meta:
        verbose_name = "ministère"
        ordering = ["position", "label"]
        constraints = [
            models.UniqueConstraint(
                Lower("label"),
                name="ministry_label_unique",
                violation_error_message="Ce ministère existe déjà.",
            )
        ]

    def __str__(self):
        return self.label
