"""Le site et l'application web, à la même adresse que l'API : pas de réglage entre domaines."""

import mimetypes
from pathlib import Path

from django.conf import settings
from django.core.exceptions import SuspiciousFileOperation
from django.http import FileResponse, Http404, HttpResponseRedirect
from django.utils._os import safe_join
from django.views.decorators.http import require_safe

TYPES = {".js": "text/javascript", ".wasm": "application/wasm", ".json": "application/json"}


@require_safe
def page(request, path=""):
    try:
        file = Path(safe_join(settings.SITE_ROOT, path))
    except (ValueError, SuspiciousFileOperation):  # hors du dossier du site
        raise Http404 from None
    if file.is_dir():
        if path and not path.endswith("/"):
            return HttpResponseRedirect(f"/{path}/")
        file /= "index.html"
    if not file.is_file():
        raise Http404
    kind = TYPES.get(file.suffix) or mimetypes.guess_type(file.name)[0]
    response = FileResponse(file.open("rb"), content_type=kind or "application/octet-stream")
    # Toujours demander s'il y a une version plus récente ; le hors ligne est géré par sw.js.
    response["Cache-Control"] = "no-cache"
    return response
