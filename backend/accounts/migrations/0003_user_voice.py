from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("accounts", "0002_leaders_and_photo")]

    operations = [
        migrations.AddField(
            model_name="user",
            name="voice",
            field=models.CharField(
                blank=True,
                choices=[
                    ("S", "Soprano"),
                    ("A", "Alto"),
                    ("T", "Ténor"),
                    ("B", "Basse"),
                    ("X", "Ne sait pas encore"),
                ],
                default="",
                help_text="Sert à proposer des chants. Vide : jamais demandée.",
                max_length=1,
                verbose_name="voix",
            ),
        ),
    ]
