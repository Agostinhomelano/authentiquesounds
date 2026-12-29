"""Photo de profil : choisie par le membre, vue par les membres connectés."""

from django.core.files.storage import default_storage
from django.db import transaction
from django.db.models import ProtectedError
from rest_framework.exceptions import ValidationError

from media import pictures
from media import services as media

from .models import User


@transaction.atomic
def set_photo(user, upload):
    """Change la photo, ou l'enlève si `upload` est vide. L'ancienne est effacée du disque."""
    user = User.objects.select_for_update().get(pk=user.pk)
    if upload is not None and media.inspect(upload).family != "image":
        raise ValidationError({"file": "Choisis une image JPG ou PNG."})
    old = user.photo
    user.photo = pictures.portrait(upload) if upload is not None else None
    if user.photo != old:
        user.save(update_fields=["photo"])
        if old:
            _erase(old)
    return user


def _erase(photo):
    """Une donnée personnelle retirée ne reste pas, sauf si la même image sert ailleurs."""
    key = photo.storage_key
    try:
        photo.delete()
    except ProtectedError:
        return
    transaction.on_commit(lambda: default_storage.delete(key))
