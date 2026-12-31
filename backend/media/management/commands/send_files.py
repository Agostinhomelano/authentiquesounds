from pathlib import Path

from django.conf import settings
from django.core.files.base import ContentFile
from django.core.files.storage import default_storage, storages
from django.core.management.base import BaseCommand, CommandError

from media import app_update
from media.models import MediaFile
from media.services import fingerprint
from media.storages import R2Storage


class Command(BaseCommand):
    help = "Copie vers R2 les fichiers de ce PC que la base connaît. Rien n'est effacé ici."

    def add_arguments(self, parser):
        parser.add_argument("--envoyer", action="store_true", help="Sans cela : compte seulement.")

    def handle(self, envoyer, **options):
        if not isinstance(storages["default"], R2Storage):
            raise CommandError("R2 n'est pas réglé : voir R2_BUCKET dans .env.example.")
        folder = Path(settings.MEDIA_ROOT)
        wanted = {media.storage_key: media.sha256 for media in MediaFile.objects.all()}
        there, sent, size, bad = 0, 0, 0, []
        for key, sha256 in wanted.items():
            if default_storage.exists(key):
                there += 1
                continue
            try:
                content = ContentFile((folder / key).read_bytes())
            except FileNotFoundError:
                bad.append(f"{key} : absent de ce PC")
                continue
            if fingerprint(content) != sha256:
                bad.append(f"{key} : abîmé")
                continue
            if envoyer:
                default_storage.save(key, content)
            sent, size = sent + 1, size + content.size
        self.stdout.write(f"Déjà en ligne : {there}")
        verb = "Envoyés" if envoyer else "À envoyer"
        self.stdout.write(f"{verb} : {sent} ({size / 1024 / 1024:.1f} Mo)")
        self.stdout.write(f"L'application se publie à part : publish_app ({app_update.FOLDER}/).")
        if bad:
            raise CommandError("Fichiers à revoir :\n" + "\n".join(bad))
