from django.db import migrations

LABELS = [
    "Diacre",
    "Prêtre",
    "Recteur",
    "Évangéliste de communauté",
    "Berger",
    "Évangéliste de district",
    "Ancien",
    "Évêque",
    "Apôtre",
    "Apôtre de district",
    "Apôtre patriarche",
]


def add(apps, schema_editor):
    ministry = apps.get_model("organizations", "Ministry")
    for position, label in enumerate(LABELS, start=1):
        ministry.objects.get_or_create(label=label, defaults={"position": position})


class Migration(migrations.Migration):
    dependencies = [("organizations", "0001_initial")]
    operations = [migrations.RunPython(add, migrations.RunPython.noop)]
