from django.db import migrations

VOICES = [("S", "Soprano"), ("A", "Alto"), ("T", "Ténor"), ("B", "Basse")]
CATEGORIES = [
    "Louanges",
    "Cantiques",
    "Adoration",
    "Communion",
    "Chants communautaires",
    "Noël",
    "Pâques",
]


def add(apps, schema_editor):
    voice = apps.get_model("library", "VoicePart")
    for position, (code, label) in enumerate(VOICES, start=1):
        voice.objects.get_or_create(code=code, defaults={"label": label, "position": position})
    category = apps.get_model("library", "Category")
    for position, label in enumerate(CATEGORIES, start=1):
        category.objects.get_or_create(label=label, defaults={"position": position})


class Migration(migrations.Migration):
    dependencies = [("library", "0001_initial")]
    operations = [migrations.RunPython(add, migrations.RunPython.noop)]
