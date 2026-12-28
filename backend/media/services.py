"""Contrôle et rangement des fichiers. On croit le contenu, jamais le nom ni le type annoncé."""

import hashlib
import warnings
from dataclasses import dataclass

import mutagen
from django.core.files.storage import default_storage
from mutagen.mp3 import MP3
from mutagen.mp4 import MP4
from mutagen.wave import WAVE
from PIL import Image
from pypdf import PdfReader
from rest_framework.exceptions import ValidationError

from .models import MediaFile

MB = 1024 * 1024
LIMITS = {"pdf": 20 * MB, "image": 10 * MB, "audio": 50 * MB}
MAX_PAGES = 100
MAX_PIXELS = 40_000_000
EXTENSIONS = {
    "application/pdf": "pdf",
    "image/jpeg": "jpg",
    "image/png": "png",
    "audio/mpeg": "mp3",
    "audio/mp4": "m4a",
    "audio/wav": "wav",
}


@dataclass
class Inspection:
    family: str  # pdf, image ou audio
    mime: str
    duration_ms: int | None = None
    page_count: int | None = None


def _pdf(upload):
    reader = PdfReader(upload)
    if reader.is_encrypted:
        raise ValidationError("Ce PDF est protégé par un mot de passe.")
    pages = len(reader.pages)
    if not 1 <= pages <= MAX_PAGES:
        raise ValidationError(f"Un PDF doit avoir entre 1 et {MAX_PAGES} pages.")
    return Inspection("pdf", "application/pdf", page_count=pages)


def _image(upload):
    with warnings.catch_warnings():
        warnings.simplefilter("ignore", Image.DecompressionBombWarning)
        with Image.open(upload, formats=["JPEG", "PNG"]) as image:
            mime, (width, height) = Image.MIME[image.format], image.size
            if width * height > MAX_PIXELS:
                raise ValidationError("Cette image est trop grande.")
            image.load()  # lit tous les pixels : une image coupée est refusée
    return Inspection("image", mime, page_count=1)


def _audio(upload):
    audio = mutagen.File(upload, options=[MP3, MP4, WAVE])
    if audio is None or not audio.info.length:
        raise ValueError("audio illisible")
    mime = {MP3: "audio/mpeg", MP4: "audio/mp4", WAVE: "audio/wav"}[type(audio)]
    return Inspection("audio", mime, duration_ms=round(audio.info.length * 1000))


def inspect(upload) -> Inspection:
    upload.seek(0)
    start = upload.read(12)
    upload.seek(0)
    if start.startswith(b"%PDF-"):
        family, check = "pdf", _pdf
    elif start.startswith((b"\xff\xd8\xff", b"\x89PNG\r\n\x1a\n")):
        family, check = "image", _image
    elif (
        start.startswith(b"ID3")
        or (start[:1] == b"\xff" and len(start) > 1 and start[1] & 0xE0 == 0xE0)
        or start[4:8] == b"ftyp"
        or (start[:4] == b"RIFF" and start[8:12] == b"WAVE")
    ):
        family, check = "audio", _audio
    else:
        raise ValidationError("Format refusé. Formats acceptés : PDF, JPG, PNG, MP3, M4A, WAV.")
    if upload.size > LIMITS[family]:
        raise ValidationError(f"Fichier trop lourd : {LIMITS[family] // MB} Mo maximum.")
    try:
        return check(upload)
    except ValidationError:
        raise
    except Exception as error:  # les bibliothèques lèvent des erreurs très variées
        raise ValidationError("Ce fichier est abîmé ou incomplet.") from error


def fingerprint(upload) -> str:
    digest = hashlib.sha256()
    upload.seek(0)
    for chunk in upload.chunks():
        digest.update(chunk)
    return digest.hexdigest()


def store(upload, sha256, inspection) -> MediaFile:
    """Range le fichier, ou renvoie celui qui existe déjà avec la même empreinte."""
    media = MediaFile.objects.filter(sha256=sha256).first()
    if media and default_storage.exists(media.storage_key):
        return media
    upload.seek(0)
    # Le nom rendu peut différer si un envoi coupé avait laissé un reste sous le même nom.
    name = f"{sha256[:2]}/{sha256}.{EXTENSIONS[inspection.mime]}"
    key = default_storage.save(name, upload)
    if media:  # la ligne existait, mais le fichier avait disparu du disque
        media.storage_key = key
        media.save(update_fields=["storage_key"])
        return media
    media, _ = MediaFile.objects.get_or_create(
        sha256=sha256,
        defaults={
            "mime": inspection.mime,
            "size": upload.size,
            "duration_ms": inspection.duration_ms,
            "page_count": inspection.page_count,
            "storage_key": key,
        },
    )
    return media
