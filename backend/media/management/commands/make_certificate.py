from django.conf import settings
from django.core.management.base import BaseCommand

from config.certificates import make_certificate


class Command(BaseCommand):
    help = "Crée le certificat du serveur d'essai, pour chiffrer les échanges."

    def add_arguments(self, parser):
        parser.add_argument(
            "address", nargs="+", help="Adresses du PC, une par réseau, par exemple 192.168.1.5"
        )

    def handle(self, address, **options):
        file = make_certificate(settings.BASE_DIR / ".secrets" / "tls", *address)
        self.stdout.write(f"Certificat prêt : {file}")
