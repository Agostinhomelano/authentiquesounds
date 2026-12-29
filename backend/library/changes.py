"""Numérote les changements du catalogue, pour que le téléphone ne recharge pas tout.

Tout ce qui apparaît sur la fiche d'un chant est suivi ici : si `WorkDetailSerializer`
montre une nouvelle table, elle doit s'ajouter à `WORKS_OF`.
"""

from django.db import transaction
from django.db.models import Q
from django.db.models.signals import post_delete, post_save, pre_save

from accounts.models import User
from organizations.models import Community, District, Ministry

from .models import (
    CatalogueState,
    Category,
    Resource,
    ResourceFile,
    VoicePart,
    Work,
    WorkAlias,
    WorkChange,
    WorkVersion,
)


def _through(lookup, attribute="pk"):
    def works(item):
        found = Work.objects.filter(**{lookup: getattr(item, attribute)})
        return found.order_by().values_list("pk", flat=True).distinct()

    return works


def _of_voice(voice):
    # Une division porte aussi le code de sa voix principale.
    voices = VoicePart.objects.filter(Q(pk=voice.pk) | Q(parent=voice.pk))
    found = Work.objects.filter(versions__resources__voice__in=voices)
    return found.order_by().values_list("pk", flat=True).distinct()


WORKS_OF = {
    Work: lambda work: [work.pk],
    WorkAlias: lambda alias: [alias.work_id],
    WorkVersion: lambda version: [version.work_id],
    Resource: _through("versions", "version_id"),
    ResourceFile: _through("versions__resources", "resource_id"),
    Category: _through("category"),
    VoicePart: _of_voice,
    User: _through("versions__resources__contributor"),
    Community: _through("versions__resources__community"),
    District: _through("versions__resources__district"),
    Ministry: _through("versions__resources__ministry"),
}


@transaction.atomic
def mark(work_ids):
    """Donne un nouveau numéro à ces chants."""
    work_ids = sorted(set(work_ids))
    if not work_ids:
        return
    CatalogueState.objects.get_or_create(pk=1)
    # Le verrou tient jusqu'à la fin de la transaction : les numéros deviennent visibles
    # dans l'ordre, et un téléphone ne peut pas en sauter un encore en cours d'écriture.
    state = CatalogueState.objects.select_for_update().get(pk=1)
    changes = [
        WorkChange(work_id=pk, seq=seq) for seq, pk in enumerate(work_ids, start=state.seq + 1)
    ]
    WorkChange.objects.bulk_create(
        changes, update_conflicts=True, unique_fields=["work_id"], update_fields=["seq"]
    )
    state.seq = changes[-1].seq
    state.save()


def _before_save(sender, instance, raw=False, **kwargs):
    """Une ressource peut changer de chant : l'ancien change aussi."""
    if raw or instance._state.adding:
        return
    if old := sender.objects.filter(pk=instance.pk).first():
        mark(WORKS_OF[sender](old))


def _after(sender, instance, raw=False, update_fields=None, **kwargs):
    # Chaque connexion enregistre le membre : seuls son nom et sa photo paraissent sur les fiches.
    shown = {"nom", "prenom", "photo"}
    if sender is User and update_fields is not None and not shown & set(update_fields):
        return
    if not raw:
        mark(WORKS_OF[sender](instance))


def connect():
    for model in WORKS_OF:
        post_save.connect(_after, sender=model, dispatch_uid=f"changes_save_{model.__name__}")
        post_delete.connect(_after, sender=model, dispatch_uid=f"changes_delete_{model.__name__}")
    for model in (Resource, WorkVersion):
        pre_save.connect(_before_save, sender=model, dispatch_uid=f"changes_old_{model.__name__}")
