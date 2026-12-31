"""Fabrique l'APK à donner aux membres.

    python tool/build_apk.py https://10.176.12.116:8090

Si le serveur change de réseau, donne ses adresses séparées par une virgule. Garde la
première d'une version à l'autre : le téléphone range ses chants sous ce nom.

Avec le certificat du serveur d'essai (manage.py make_certificate), l'application
n'accepte que ce serveur. Pour un serveur en ligne, ajoute --public.

Les pièces de Flutter sont prises dans le cache du PC, pas sur Internet : elles
pèsent 87 Mo. Elles sont rangées une fois à côté de Flutter.
"""

import base64
import os
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
FLUTTER = Path(shutil.which("flutter.bat") or shutil.which("flutter")).resolve().parent.parent
ENGINE = FLUTTER / "bin/cache/artifacts/engine"
VERSION = "1.0.0-" + (FLUTTER / "bin/cache/engine.stamp").read_text().strip()
STORE = FLUTTER.parent / "flutter-pieces"
GROUP = STORE / "download.flutter.io/io/flutter"

POM = """<project xmlns="http://maven.apache.org/POM/4.0.0"><modelVersion>4.0.0</modelVersion>
<groupId>io.flutter</groupId><artifactId>{name}</artifactId><version>{version}</version>{more}</project>
"""


def piece(name, source, wanted, more=""):
    folder = GROUP / name / VERSION
    jar = folder / f"{name}-{VERSION}.jar"
    if jar.exists():
        return
    folder.mkdir(parents=True, exist_ok=True)
    part = jar.with_suffix(".part")
    with zipfile.ZipFile(source) as old, zipfile.ZipFile(part, "w", zipfile.ZIP_DEFLATED) as new:
        for entry in old.infolist():
            if wanted(entry.filename):
                new.writestr(entry, old.read(entry), zipfile.ZIP_DEFLATED)
    pom = POM.format(name=name, version=VERSION, more=more)
    (folder / f"{name}-{VERSION}.pom").write_text(pom, encoding="utf8")
    part.replace(jar)


def embedding_dependencies():
    """Les mêmes que pour la version d'essai, déjà connues de Gradle."""
    cache = Path.home() / ".gradle/caches/modules-2/files-2.1/io.flutter/flutter_embedding_debug"
    text = next((cache / VERSION).rglob("*.pom")).read_text(encoding="utf8")
    start = text.index("<dependencies>")
    return text[start : text.index("</dependencies>") + len("</dependencies>")]


def authority():
    file = HERE.parent / "backend/.secrets/tls/authority.pem"
    return base64.b64encode(file.read_bytes()).decode()


def main(server, public=False):
    if not all(address.startswith("https://") for address in server.split(",")):
        sys.exit("L'adresse doit commencer par https:// : tout passe chiffré.")
    is_library = lambda name: name.startswith("lib/")  # noqa: E731
    piece("arm64_v8a_release", ENGINE / "android-arm64-release/flutter.jar", is_library)
    piece("armeabi_v7a_release", ENGINE / "android-arm-release/flutter.jar", is_library)
    piece(
        "flutter_embedding_release",
        ENGINE / "android-arm64-release/flutter.jar",
        lambda name: not is_library(name),
        embedding_dependencies(),
    )
    subprocess.run(
        [
            str(FLUTTER / "bin" / ("flutter.bat" if os.name == "nt" else "flutter")),
            *("build", "apk", "--release", "--no-pub"),
            *("--target-platform", "android-arm,android-arm64"),
            f"--dart-define=API_URL={server}",
            *([] if public else [f"--dart-define=SERVER_CA={authority()}"]),
        ],
        cwd=HERE,
        env={**os.environ, "FLUTTER_STORAGE_BASE_URL": STORE.as_uri()},
        check=True,
    )


if __name__ == "__main__":
    main(sys.argv[1], public="--public" in sys.argv)
