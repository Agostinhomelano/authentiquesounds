"""Envoi d'un fichier avec reprise (en-tête Range), nécessaire pour avancer dans un audio."""

import re

from django.core import signing
from django.core.files.storage import default_storage
from django.http import FileResponse, HttpResponse, StreamingHttpResponse

CHUNK = 64 * 1024
KEY_LIFE = 60 * 60


def listening_key(resource_id):
    """Le lecteur du téléphone n'envoie pas la session : cette clé ouvre un seul contenu, 1 h."""
    return signing.dumps(str(resource_id), salt="listening")


def key_opens(key, resource_id):
    try:
        return signing.loads(key, salt="listening", max_age=KEY_LIFE) == str(resource_id)
    except signing.BadSignature:
        return False


def _read(file, remaining):
    with file:
        while remaining > 0 and (data := file.read(min(CHUNK, remaining))):
            remaining -= len(data)
            yield data


def serve(request, media, filename, download=False):
    etag = f'"{media.sha256}"'
    match = re.fullmatch(r"bytes=(\d{0,18})-(\d{0,18})", request.headers.get("Range", ""))
    condition = request.headers.get("If-Range")
    first = last = None
    if match and any(match.groups()) and condition in (None, etag):
        start, end = match.groups()
        if start:
            first, last = int(start), min(int(end or media.size - 1), media.size - 1)
        else:
            first, last = max(0, media.size - int(end)), media.size - 1
        if first > last:
            return HttpResponse(status=416, headers={"Content-Range": f"bytes */{media.size}"})
    file = default_storage.open(media.storage_key, "rb")
    if first is None:
        response = FileResponse(
            file, content_type=media.mime, filename=filename, as_attachment=download
        )
    else:
        file.seek(first)
        response = StreamingHttpResponse(
            _read(file, last - first + 1), status=206, content_type=media.mime
        )
        response["Content-Range"] = f"bytes {first}-{last}/{media.size}"
        response["Content-Length"] = str(last - first + 1)
    response["Accept-Ranges"] = "bytes"
    response["ETag"] = etag
    response["Cache-Control"] = "private, max-age=86400"
    return response
