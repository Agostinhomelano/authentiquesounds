"""La dernière version de l'application, que les téléphones viennent chercher."""

import hashlib
import json
import shutil
from pathlib import Path
from types import SimpleNamespace

from django.conf import settings
from drf_spectacular.types import OpenApiTypes
from drf_spectacular.utils import extend_schema
from rest_framework import serializers
from rest_framework.exceptions import NotFound
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.reverse import reverse
from rest_framework.views import APIView

from .streaming import serve

APPLICATION = "cd.enaa.authentic_sounds"
FOLDER = "app"
MIME = "application/vnd.android.package-archive"


class Refused(Exception):
    """Cette version ne peut pas être publiée."""


def _folder():
    return Path(settings.MEDIA_ROOT) / FOLDER


def latest():
    try:
        return json.loads((_folder() / "latest.json").read_text(encoding="utf8"))
    except FileNotFoundError:
        return None


def publish(build_folder, notes=""):
    """Publie l'APK de ce dossier. Sa version vient de la fabrication, pas d'une saisie."""
    source = Path(build_folder)
    try:
        made = json.loads((source / "output-metadata.json").read_text(encoding="utf8"))
    except FileNotFoundError:
        raise Refused(f"Pas d'APK fabriqué dans {source}.") from None
    if made["applicationId"] != APPLICATION or made["variantName"] != "release":
        raise Refused("Ce n'est pas la version à publier d'Authentic Sounds.")
    [element] = made["elements"]
    now = latest()
    if now and element["versionCode"] <= now["build"]:
        raise Refused(
            f"La version {now['version']}+{now['build']} est déjà publiée. "
            "Augmente le numéro dans mobile/pubspec.yaml et refais l'APK."
        )
    apk = source / element["outputFile"]
    with apk.open("rb") as file:
        sha256 = hashlib.file_digest(file, "sha256").hexdigest()
    folder = _folder()
    folder.mkdir(parents=True, exist_ok=True)
    name = f"{sha256[:16]}.apk"
    shutil.copyfile(apk, folder / name)
    release = {
        "version": element["versionName"],
        "build": element["versionCode"],
        "size": apk.stat().st_size,
        "sha256": sha256,
        "notes": notes,
    }
    # L'annonce ne change qu'une fois le fichier entièrement copié.
    draft = folder / "latest.part"
    draft.write_text(json.dumps(release, ensure_ascii=False), encoding="utf8")
    draft.replace(folder / "latest.json")
    for old in folder.glob("*.apk"):
        if old.name != name:
            try:
                old.unlink()
            except PermissionError:
                pass  # un téléphone le lit encore : il partira la prochaine fois
    return release


class AppReleaseSerializer(serializers.Serializer):
    version = serializers.CharField()
    build = serializers.IntegerField()
    size = serializers.IntegerField()
    sha256 = serializers.CharField()
    notes = serializers.CharField()
    url = serializers.CharField()


class AppLatestView(APIView):
    """La dernière version publiée. Ouvert au visiteur : lui aussi met à jour."""

    permission_classes = [AllowAny]

    @extend_schema(responses=AppReleaseSerializer)
    def get(self, request):
        release = latest()
        if release is None:
            raise NotFound
        return Response({**release, "url": reverse("app-file")})


class AppFileView(APIView):
    """L'APK. Accepte Range, pour reprendre après une coupure."""

    permission_classes = [AllowAny]

    @extend_schema(responses={(200, MIME): OpenApiTypes.BINARY})
    def get(self, request):
        release = latest()
        if release is None:
            raise NotFound
        key = f"{FOLDER}/{release['sha256'][:16]}.apk"
        file = SimpleNamespace(
            sha256=release["sha256"], size=release["size"], storage_key=key, mime=MIME
        )
        return serve(request, file, f"authentic-sounds-{release['version']}.apk", True)
