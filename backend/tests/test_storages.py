"""R2 sans réseau : un faux bucket vérifie ce que Django lui envoie."""

import hashlib
import io
import urllib.error
from datetime import UTC, datetime
from email.message import Message
from urllib.parse import parse_qs, urlsplit

import pytest
import samples
from django.core.files.storage import default_storage
from django.core.management import CommandError, call_command
from django.http import Http404

from config import site
from media import services, storages, streaming
from media.models import MediaFile

NOW = datetime(2013, 5, 24, tzinfo=UTC)
KEYS = ("AKIAIOSFODNN7EXAMPLE", "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", "us-east-1")
HOST = "examplebucket.s3.amazonaws.com"


def test_signatures_match_the_published_examples():
    """Exemples de la documentation d'AWS : un lien de lecture, puis un envoi."""
    signer = storages.Signer(*KEYS)
    link = signer.link(HOST, "/test.txt", 86400, {}, NOW)
    assert link.endswith("=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404")
    payload = hashlib.sha256(b"Welcome to Amazon S3.").hexdigest()
    extra = {"date": "Fri, 24 May 2013 00:00:00 GMT", "x-amz-storage-class": "REDUCED_REDUNDANCY"}
    headers = signer.headers("PUT", HOST, "/test%24file.text", payload, extra, NOW)
    assert headers["authorization"].endswith(
        "=98ad721746da40c64f1a55b78f14c238d841ea1380cd77a1b5971af0ece108bd"
    )


class Answer(io.BytesIO):
    def __init__(self, data=b"", size=0):
        super().__init__(data)
        self.headers = {"Content-Length": str(size or len(data))}


@pytest.fixture
def bucket(settings, monkeypatch):
    files = {}

    def send(request, timeout):
        assert request.full_url.startswith("https://compte.r2.cloudflarestorage.com/chants/")
        assert "secrete" not in str(request.header_items()) + request.full_url
        name = request.full_url.split("/chants/")[1]
        if request.method == "PUT":
            sha256 = hashlib.sha256(request.data).hexdigest()
            assert request.get_header("X-amz-content-sha256") == sha256
            assert request.get_header("X-amz-meta-sha256") == sha256
            files[name] = request.data
        elif request.method == "DELETE":
            files.pop(name, None)
        elif name not in files:
            raise urllib.error.HTTPError(request.full_url, 404, "", Message(), io.BytesIO())
        elif request.method == "HEAD":
            return Answer(size=len(files[name]))
        else:
            return Answer(files[name])
        return Answer()

    monkeypatch.setattr(storages._opener, "open", send)
    settings.STORAGES = {
        **settings.STORAGES,
        "default": {
            "BACKEND": "media.storages.R2Storage",
            "OPTIONS": dict(
                account="compte", bucket="chants", access_key="publique", secret_key="secrete"
            ),
        },
    }
    return files


def test_bucket_keeps_reads_and_deletes(bucket):
    name = default_storage.save("ab/x.mp3", samples.upload(b"un chant"))
    assert name == "ab/x.mp3" and default_storage.exists(name) and default_storage.size(name) == 8
    with default_storage.open(name) as file:
        assert file.read() == b"un chant"
    default_storage.delete(name)
    assert not default_storage.exists(name) and bucket == {}
    with pytest.raises(FileNotFoundError):
        default_storage.open(name)


def test_big_files_leave_by_a_short_link(bucket, rf, monkeypatch):
    def ask(mime, size, download=False):
        media = MediaFile(sha256="a" * 64, mime=mime, size=size, storage_key="aa/a.x")
        return streaming.serve(rf.get("/"), media, "grâce.x", download)

    score = ask("application/pdf", 10**6, True)
    assert score.status_code == 302 and score["Cache-Control"] == "no-store"
    query = parse_qs(urlsplit(score["Location"]).query)
    assert query["X-Amz-Expires"] == ["300"]
    assert query["response-content-type"] == ["application/pdf"]
    assert query["response-content-disposition"][0].startswith("attachment")
    assert "secrete" not in score["Location"]
    assert "X-Amz-Expires=3600&" in ask("audio/mpeg", 10**6)["Location"]
    # Une petite image passe par Django, qui la laisse garder par le téléphone.
    bucket["aa/a.x"] = b"image"
    small = ask("image/jpeg", 5)
    assert small.status_code == 200 and b"".join(small.streaming_content) == b"image"


@pytest.mark.django_db
def test_private_score_never_gets_a_link(bucket, as_user, make_user, api, monkeypatch):
    """L'autorisation passe avant l'adresse : sans droit, pas de lien."""
    monkeypatch.setattr(streaming, "DIRECT", 0)
    leader = as_user(make_user("d@exemple.cd", role="DIRIGEANT"))
    sent = leader.post(
        "/api/v1/contributions/",
        {"kind": "SCORE", "title": "Grâce infinie", "files": [samples.upload(samples.pdf())]},
        format="multipart",
        headers={"Idempotency-Key": "0b9f8d7a-8433-41bf-a12c-b226edf0b20c"},
    )
    assert sent.status_code == 201, sent.data
    url = f"/api/v1/resources/{sent.data['resource']['id']}/files/1/"
    singer = as_user(make_user("c@exemple.cd"))
    for page in (url, f"{url}download/"):
        assert leader.get(page).status_code == 302
        assert singer.get(page).status_code == 404
        assert api.get(page).status_code in (401, 404)


@pytest.mark.django_db
def test_files_of_this_pc_are_sent_once(settings, tmp_path, request, capsys):
    file = samples.upload(samples.pdf())
    media = services.store(file, services.fingerprint(file), services.inspect(file))
    with pytest.raises(CommandError, match="R2"):
        call_command("send_files")
    bucket = request.getfixturevalue("bucket")
    call_command("send_files")
    assert bucket == {} and "À envoyer : 1" in capsys.readouterr().out
    call_command("send_files", envoyer=True)
    assert hashlib.sha256(bucket[media.storage_key]).hexdigest() == media.sha256
    call_command("send_files", envoyer=True)
    assert "Déjà en ligne : 1" in capsys.readouterr().out
    bucket.clear()
    (tmp_path / media.storage_key).write_bytes(b"autre chose")
    with pytest.raises(CommandError, match="abîmé"):
        call_command("send_files", envoyer=True)
    assert bucket == {}


def test_site_serves_its_folder_and_nothing_else(settings, tmp_path, rf):
    root = tmp_path / "site"
    (root / "app").mkdir(parents=True)
    (root / "index.html").write_text("accueil")
    (root / "app/index.html").write_text("application")
    (root / "app/x.wasm").write_bytes(b"0")
    (tmp_path / "secret.pem").write_text("clé")
    settings.SITE_ROOT = str(root)

    def body(path):
        return b"".join(site.page(rf.get("/"), path).streaming_content)

    assert (body(""), body("app/")) == (b"accueil", b"application")
    assert site.page(rf.get("/"), "app")["Location"] == "/app/"
    assert site.page(rf.get("/"), "app/x.wasm")["Content-Type"] == "application/wasm"
    for path in ("../secret.pem", "absent.js", "//x/../../secret.pem"):
        with pytest.raises(Http404):
            site.page(rf.get("/"), path)
