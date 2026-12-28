from django.apps import AppConfig


class LibraryConfig(AppConfig):
    name = "library"
    verbose_name = "Bibliothèque musicale"

    def ready(self):
        from .changes import connect

        connect()
