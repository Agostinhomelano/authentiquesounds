import io
import math
import struct
import uuid
import wave

from django.conf import settings
from django.core.files.uploadedfile import SimpleUploadedFile
from django.core.management.base import BaseCommand, CommandError
from django.db import transaction

from accounts.models import Role, User
from contributions.services import publish
from library.models import Category, VoicePart, Work
from organizations.models import ApostolicField, Community, District, Flock

# Textes écrits pour l'exemple, libres de droits. Ce ne sont pas des chants de l'Église.
SONGS = [
    (
        "Grâce infinie",
        "Cantiques",
        "SAT",
        "Ta grâce infinie m'a trouvé\nquand je marchais sans toi.\n"
        "Ta main, Seigneur, m'a relevé,\net je chante avec joie.\n\n"
        "Refrain\nGrâce infinie, grâce infinie,\ntu me conduis jusqu'à lui.\n\n"
        "Ta lumière a guidé mes pas\ndans la nuit du chemin.\n"
        "Ton amour ne me quitte pas,\ntu me tiens par la main.",
    ),
    ("Chantez au Seigneur", "Louanges", "SATB", ""),
    ("Source de vie", "Adoration", "A", ""),
    (
        "Ta parole demeure",
        "Cantiques",
        "",
        "Ta parole demeure en moi,\nelle éclaire mon chemin.\n\n"
        "Refrain\nParle, Seigneur, je t'écoute,\nta grâce me suffit.",
    ),
]
NOTES = {"S": 523, "A": 392, "T": 262, "B": 196}


def tone(frequency, seconds=20):
    """Un son simple par voix, pour essayer le lecteur."""
    out, rate = io.BytesIO(), 8000
    with wave.open(out, "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(rate)
        samples = (
            int(6000 * math.sin(2 * math.pi * frequency * i / rate) * (1 - i % rate / rate))
            for i in range(rate * seconds)
        )
        file.writeframes(b"".join(struct.pack("<h", s) for s in samples))
    return SimpleUploadedFile("exemple.wav", out.getvalue())


class Command(BaseCommand):
    help = "Ajoute des structures et des chants d'exemple, pour essayer en développement."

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
        self.add_songs(Community.objects.get(name="Cité Verte", district=ngafula))
        self.stdout.write(self.style.SUCCESS("Structures et chants d'exemple prêts."))

    def add_songs(self, community):
        # Compte sans mot de passe : personne ne peut s'y connecter.
        author, _ = User.objects.get_or_create(
            email="dirigeant.exemple@localhost",
            defaults={
                "nom": "Mukendi",
                "prenom": "Jean",
                "sex": "M",
                "role": Role.DIRIGEANT,
                "community": community,
                "password": "!",
            },
        )
        for title, category, voices, text in SONGS:
            contents = [{"kind": "AUDIO", "voice": voice} for voice in voices]
            if text:
                contents.append({"kind": "LYRICS", "text": text, "language": "Français"})
            for content in contents:
                key = uuid.uuid5(uuid.NAMESPACE_URL, f"exemple/{title}/{content.get('voice')}")
                if voice := content.get("voice"):
                    content["files"] = [tone(NOTES[voice] + len(title))]
                    content["voice"] = VoicePart.objects.get(code=voice)
                if work := Work.objects.filter(title=title).first():
                    content["work"] = work
                else:
                    content["new_work"] = {
                        "title": title,
                        "category": Category.objects.filter(label=category).first(),
                    }
                publish(author, key, similar_choice="DISTINCT", **content)
