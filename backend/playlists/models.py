from django.conf import settings
from django.db import models
from django.db.models import Q

from common.models import SyncedModel


class ListKind(models.TextChoices):
    PLAYLIST = "PLAYLIST", "Playlist"
    ACTIVITY = "ACTIVITY", "Activité"
    FAVORITE = "FAVORITE", "Favoris"


class SongList(SyncedModel):
    """Les chants d'un membre, ou ceux d'une activité : concert, répétition, culte."""

    owner = models.ForeignKey(
        settings.AUTH_USER_MODEL, models.CASCADE, related_name="song_lists", verbose_name="auteur"
    )
    kind = models.CharField("type", max_length=8, choices=ListKind, default=ListKind.PLAYLIST)
    title = models.CharField("nom", max_length=80)
    date = models.DateField("date", null=True, blank=True)
    is_shared = models.BooleanField("visible par tous les membres", default=False)

    class Meta:
        verbose_name = "liste de chants"
        verbose_name_plural = "listes de chants"
        ordering = ["-created_at"]
        constraints = [
            models.CheckConstraint(
                condition=Q(kind="ACTIVITY") | Q(date=None, is_shared=False),
                name="song_list_playlist_is_private",
            ),
            models.UniqueConstraint(
                fields=["owner"], condition=Q(kind="FAVORITE"), name="song_list_favorites_once"
            ),
        ]

    def __str__(self):
        return self.title


class SongListItem(SyncedModel):
    song_list = models.ForeignKey(SongList, models.CASCADE, related_name="items")
    work = models.ForeignKey("library.Work", models.CASCADE, related_name="+", verbose_name="chant")
    position = models.PositiveSmallIntegerField(default=0)

    class Meta:
        verbose_name = "chant de la liste"
        ordering = ["position", "created_at"]
        constraints = [
            models.UniqueConstraint(fields=["song_list", "work"], name="song_list_work_once")
        ]

    def __str__(self):
        return f"{self.song_list} · {self.work}"
