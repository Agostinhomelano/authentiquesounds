"""Assemble le site complet dans build/site : la présentation, et l'application sous /app/.

python tool/build_web.py
python tool/web.py          puis http://localhost:8080
"""

import hashlib
import json
import os
import shutil
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
SITE = HERE / "build/site"
FLUTTER = Path(shutil.which("flutter.bat" if os.name == "nt" else "flutter") or "flutter")
# Inutiles aux visiteurs, ou remplacés par ceux du site.
UNUSED = (
    "*.symbols",
    "*.map",
    "flutter_service_worker.js",
    "manifest.json",
    "skwasm*",
    "wimp*",
    ".last*",
)


def assemble():
    if SITE.exists():
        shutil.rmtree(SITE)
    shutil.copytree(HERE / "site", SITE)
    shutil.copytree(HERE / "build/web", SITE / "app", ignore=shutil.ignore_patterns(*UNUSED))
    shutil.copytree(HERE / "web/icons", SITE / "icons")
    shutil.copy(HERE / "web/favicon.png", SITE / "icons")
    shutil.copy(HERE / "assets/icon/icone.svg", SITE / "icons")
    shutil.copy(HERE / "assets/art/embleme.svg", SITE / "images")
    (SITE / "fonts").mkdir()
    for font in ("Gloock", "Figtree"):
        shutil.copy(HERE / f"assets/fonts/{font}.ttf", SITE / "fonts")


def offline():
    """Dit au navigateur quoi garder, et change de version dès qu'un fichier change."""
    digest, kept = hashlib.sha256(), []
    for file in sorted(path for path in SITE.rglob("*") if path.is_file()):
        path = "/" + file.relative_to(SITE).as_posix()
        digest.update(path.encode() + file.read_bytes())
        # Chaque navigateur a son moteur d'affichage : il garde le sien en l'utilisant.
        if "/canvaskit/" not in path and not path.endswith(("sw.js", "NOTICES")):
            kept.append(path.removesuffix("index.html"))
    worker = SITE / "sw.js"
    text = worker.read_text(encoding="utf8")
    text = text.replace("__VERSION__", digest.hexdigest()[:12])
    text = text.replace("__FILES__", json.dumps(kept))
    worker.write_text(text, encoding="utf8", newline="\n")


if __name__ == "__main__":
    subprocess.run(  # noqa: S603
        [
            *(str(FLUTTER), "build", "web", "--release", "--no-pub", "--base-href", "/app/"),
            *("--no-web-resources-cdn", "--no-wasm-dry-run"),
        ],
        cwd=HERE,
        check=True,
    )
    assemble()
    offline()
    size = sum(path.stat().st_size for path in SITE.rglob("*") if path.is_file())
    print(f"Site prêt : {SITE} ({size / 1e6:.0f} Mo)")
