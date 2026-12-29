"""Images des chants : la photo choisie, ou à défaut la première page de la partition."""

import io

import pypdfium2
from django.core.files.base import ContentFile
from django.core.files.storage import default_storage
from PIL import Image, ImageOps

from .services import Inspection, fingerprint, store

SIDE = 640  # assez net sur un téléphone, et environ 60 Ko


def _store(image):
    """Taille réduite, et sans les données cachées d'une photo (lieu, appareil)."""
    image = ImageOps.exif_transpose(image).convert("RGB")
    image = ImageOps.fit(image, (SIDE, SIDE), centering=(0.5, 0.0 if _tall(image) else 0.5))
    out = io.BytesIO()
    image.save(out, "JPEG", quality=82, optimize=True)
    content = ContentFile(out.getvalue(), "image.jpg")
    return store(content, fingerprint(content), Inspection("image", "image/jpeg", page_count=1))


def _tall(image):
    # Une page de partition se reconnaît à son titre, en haut.
    return image.height > image.width * 1.3


def from_upload(upload):
    upload.seek(0)
    with Image.open(upload, formats=["JPEG", "PNG"]) as image:
        return _store(image)


def from_score(media):
    """Photo de la première page, ou rien si elle ne peut pas être dessinée."""
    try:
        with default_storage.open(media.storage_key, "rb") as file:
            if media.mime != "application/pdf":
                with Image.open(file) as image:
                    return _store(image)
            document = pypdfium2.PdfDocument(file.read())
            try:
                page = document[0]
                scale = min(4, 1000 / max(1, page.get_width()))
                return _store(page.render(scale=scale).to_pil())
            finally:
                document.close()
    except Exception:  # une image manquante ne doit jamais bloquer une publication
        return None
