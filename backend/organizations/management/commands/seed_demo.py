from django.conf import settings
from django.core.management.base import BaseCommand, CommandError
from django.db import transaction

from organizations.models import ApostolicField, Community, District, Flock


class Command(BaseCommand):
    help = "Ajoute quelques structures d'exemple, pour essayer l'inscription en développement."

    @transaction.atomic
    def handle(self, *args, **options):
        if not settings.DEBUG:
            raise CommandError("Données d'exemple refusées hors développement (DEBUG=False).")
        field, _ = ApostolicField.objects.get_or_create(name="Kinshasa")
        ngafula, _ = District.objects.get_or_create(name="Mont Ngafula", field=field)
        lemba, _ = District.objects.get_or_create(name="Lemba", field=field)
        north, _ = Flock.objects.get_or_create(name="Bergerie Nord", district=ngafula)
        for name, district, flock in [
            ("Cité Verte", ngafula, north),
            ("Mama Mobutu", ngafula, north),
            ("Kimwenza", ngafula, None),
            ("Lemba Terminus", lemba, None),
        ]:
            Community.objects.get_or_create(name=name, district=district, defaults={"flock": flock})
        self.stdout.write(self.style.SUCCESS("Structures d'exemple prêtes."))
