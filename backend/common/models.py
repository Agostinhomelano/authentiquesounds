import os
import time
import uuid

from django.db import models


def uuid7() -> uuid.UUID:
    """Identifiant unique qui se trie par date de création (RFC 9562)."""
    value = (time.time_ns() // 1_000_000) << 80 | int.from_bytes(os.urandom(10))
    value = value & ~(0xF << 76) | 0x7 << 76
    value = value & ~(0x3 << 62) | 0x2 << 62
    return uuid.UUID(int=value)


class SyncedModel(models.Model):
    """Base des tables que le téléphone et le serveur local recopieront."""

    id = models.UUIDField(primary_key=True, default=uuid7, editable=False)
    row_version = models.PositiveIntegerField(default=1, editable=False)
    created_at = models.DateTimeField("créé le", auto_now_add=True)
    updated_at = models.DateTimeField("modifié le", auto_now=True)

    class Meta:
        abstract = True

    def save(self, *args, **kwargs):
        if not self._state.adding:
            self.row_version += 1
            if kwargs.get("update_fields") is not None:
                kwargs["update_fields"] = {*kwargs["update_fields"], "row_version", "updated_at"}
        super().save(*args, **kwargs)
