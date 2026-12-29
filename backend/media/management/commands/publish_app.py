from django.core.management.base import BaseCommand, CommandError

from media import app_update


class Command(BaseCommand):
    help = "Propose une nouvelle version de l'application à tous les téléphones."

    def add_arguments(self, parser):
        parser.add_argument("dossier", help="mobile/build/app/outputs/apk/release")
        parser.add_argument("--notes", default="", help="Ce qui change, en une phrase.")

    def handle(self, dossier, notes, **options):
        try:
            release = app_update.publish(dossier, notes)
        except app_update.Refused as error:
            raise CommandError(str(error)) from None
        self.stdout.write(f"Version {release['version']}+{release['build']} publiée.")
