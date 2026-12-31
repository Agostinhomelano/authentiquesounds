"""Où vivent les fichiers : le disque de ce PC, ou un bucket Cloudflare R2 privé en ligne.

R2 parle le langage de S3. Il suffit de signer chaque demande (AWS Signature V4) : une
vingtaine de lignes, plutôt qu'une bibliothèque de 15 Mo dont on n'utiliserait que cela.
"""

import hashlib
import hmac
import tempfile
import urllib.error
import urllib.request
from datetime import UTC, datetime
from pathlib import Path
from urllib.parse import quote, urlencode

from django.core.files.base import File
from django.core.files.storage import FileSystemStorage, Storage
from django.utils.deconstruct import deconstructible

TIMEOUT = 60
IN_MEMORY = 5 * 1024 * 1024
UNSIGNED = "UNSIGNED-PAYLOAD"


class LocalStorage(FileSystemStorage):
    def link(self, name, **_):
        """Le disque n'a pas d'adresse : Django envoie lui-même le fichier."""
        return None

    def replace(self, name, data):
        """Remplace d'un seul coup : personne ne lit un fichier à moitié écrit."""
        target = Path(self.path(name))
        target.parent.mkdir(parents=True, exist_ok=True)
        draft = target.with_suffix(".part")
        draft.write_bytes(data)
        draft.replace(target)


class Signer:
    def __init__(self, access_key, secret_key, region="auto"):
        self.access_key, self.secret_key, self.region = access_key, secret_key, region

    def _sign(self, method, path, query, headers, payload, now):
        scope = f"{now:%Y%m%d}/{self.region}/s3/aws4_request"
        names = ";".join(sorted(headers))
        canonical = "\n".join(
            [
                method,
                path,
                query,
                *(f"{name}:{headers[name]}" for name in sorted(headers)),
                "",
                names,
                payload,
            ]
        )
        text = "\n".join(
            [
                "AWS4-HMAC-SHA256",
                f"{now:%Y%m%dT%H%M%SZ}",
                scope,
                hashlib.sha256(canonical.encode()).hexdigest(),
            ]
        )
        key = f"AWS4{self.secret_key}".encode()
        for part in (*scope.split("/"), text):
            key = hmac.new(key, part.encode(), hashlib.sha256).digest()
        return scope, names, key.hex()

    def headers(self, method, host, path, payload, extra, now):
        """En-têtes d'une demande que Django fait lui-même."""
        headers = {
            "host": host,
            "x-amz-content-sha256": payload,
            "x-amz-date": f"{now:%Y%m%dT%H%M%SZ}",
            **extra,
        }
        scope, names, signature = self._sign(method, path, "", headers, payload, now)
        headers["authorization"] = (
            f"AWS4-HMAC-SHA256 Credential={self.access_key}/{scope}, "
            f"SignedHeaders={names}, Signature={signature}"
        )
        return headers

    def link(self, host, path, seconds, extra, now):
        """Adresse qui ouvre un seul fichier, en lecture, pour un temps limité."""
        query = {
            "X-Amz-Algorithm": "AWS4-HMAC-SHA256",
            "X-Amz-Credential": f"{self.access_key}/{now:%Y%m%d}/{self.region}/s3/aws4_request",
            "X-Amz-Date": f"{now:%Y%m%dT%H%M%SZ}",
            "X-Amz-Expires": str(seconds),
            "X-Amz-SignedHeaders": "host",
            **extra,
        }
        query = urlencode(sorted(query.items()), quote_via=quote, safe="-_.~")
        *_, signature = self._sign("GET", path, query, {"host": host}, UNSIGNED, now)
        return f"https://{host}{path}?{query}&X-Amz-Signature={signature}"


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_):
        return None  # une demande signée ne part jamais ailleurs


_opener = urllib.request.build_opener(NoRedirect)


@deconstructible
class R2Storage(Storage):
    """Le bucket reste privé. Les clés ne quittent jamais Django."""

    def __init__(self, account, bucket, access_key, secret_key):
        self.host = f"{account}.r2.cloudflarestorage.com"
        self.bucket = bucket
        self.signer = Signer(access_key, secret_key)

    def _path(self, name):
        return quote(f"/{self.bucket}/{name}", safe="/-_.~")

    def _call(self, method, name, data=None, extra=None):
        path = self._path(name)
        payload = hashlib.sha256(data or b"").hexdigest()
        headers = self.signer.headers(
            method, self.host, path, payload, extra or {}, datetime.now(UTC)
        )
        request = urllib.request.Request(  # noqa: S310
            f"https://{self.host}{path}", data, headers, method=method
        )
        try:
            return _opener.open(request, timeout=TIMEOUT)
        except urllib.error.HTTPError as error:
            error.close()
            if error.code == 404:
                raise FileNotFoundError(name) from None
            raise OSError(f"R2 a répondu {error.code} pour {method}.") from None

    def _open(self, name, mode="rb"):
        if mode != "rb":
            raise ValueError("Un fichier de R2 se lit, ou se remplace en entier.")
        copy = tempfile.SpooledTemporaryFile(max_size=IN_MEMORY)  # noqa: SIM115
        with self._call("GET", name) as answer:
            while data := answer.read(1 << 16):
                copy.write(data)
        copy.seek(0)
        return File(copy, name)

    def _save(self, name, content):
        content.seek(0)
        self.replace(name, content.read())
        return name

    def replace(self, name, data):
        # R2 recalcule l'empreinte signée : un envoi abîmé est refusé. L'autre copie de
        # l'empreinte revient avec le fichier, et le téléphone la contrôle.
        extra = {"x-amz-meta-sha256": hashlib.sha256(data).hexdigest()}
        self._call("PUT", name, data, extra).close()

    def get_available_name(self, name, max_length=None):
        return name  # rangé par empreinte : même nom, même contenu

    def exists(self, name):
        try:
            self._call("HEAD", name).close()
        except FileNotFoundError:
            return False
        return True

    def size(self, name):
        with self._call("HEAD", name) as answer:
            return int(answer.headers["Content-Length"])

    def delete(self, name):
        self._call("DELETE", name).close()

    def link(self, name, *, mime, disposition, seconds):
        extra = {
            "response-cache-control": "private, max-age=86400",
            "response-content-disposition": disposition,
            "response-content-type": mime,
        }
        now = datetime.now(UTC)
        return self.signer.link(self.host, self._path(name), seconds, extra, now)
