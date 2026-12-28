from django.core.exceptions import ValidationError
from django.db import models, transaction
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

    def _left_behind(self):
        return self.communities.exclude(district_id=self.district_id)

    def clean(self):
        super().clean()
        taken = {
            name.lower()
            for name in Community.objects.filter(district_id=self.district_id).values_list(
                "name", flat=True
            )
        }
        if twins := [c.name for c in self._left_behind() if c.name.lower() in taken]:
            raise ValidationError(
                {"district": f"Ce district a déjà une communauté nommée : {', '.join(twins)}."}
            )

    @transaction.atomic
    def save(self, *args, **kwargs):
        """Une bergerie qui change de district emmène ses communautés."""
        super().save(*args, **kwargs)
        for community in self._left_behind():
            community.district_id = self.district_id
            community.save()


class Community(Structure):
    """Rattachée à une bergerie, ou directement au district quand il n'y en a pas.

    `district` est toujours rempli ; avec une bergerie, c'est forcément le sien.
    """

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
