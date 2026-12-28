import pytest
import samples
from django.core.files.storage import default_storage
from rest_framework.exceptions import ValidationError

from common.text import normalize, similarity
from media import services
from media.models import MediaFile


@pytest.mark.parametrize(
    "content, family, mime",
    [
        (samples.pdf(3), "pdf", "application/pdf"),
        (samples.image("PNG"), "image", "image/png"),
        (samples.image("JPEG"), "image", "image/jpeg"),
        (samples.mp3(), "audio", "audio/mpeg"),
        (samples.m4a(), "audio", "audio/mp4"),
        (samples.wav(), "audio", "audio/wav"),
    ],
    ids=["pdf", "png", "jpg", "mp3", "m4a", "wav"],
)
def test_real_formats_are_recognised_whatever_the_name(content, family, mime):
    found = services.inspect(samples.upload(content, "menteur.exe"))
    assert (found.family, found.mime) == (family, mime)


def test_pages_and_duration_are_measured():
    assert services.inspect(samples.upload(samples.pdf(3))).page_count == 3
    assert services.inspect(samples.upload(samples.wav(2))).duration_ms == 2000
    assert services.inspect(samples.upload(samples.m4a(2))).duration_ms == 2000
    assert abs(services.inspect(samples.upload(samples.mp3(80))).duration_ms - 2090) < 60


@pytest.mark.parametrize(
    "content",
    [
        b"",
        b"MZ programme",
        b"<html><script>alert(1)</script></html>",
        b"%PDF-1.7 rien d'autre",
        samples.pdf(password="secret"),
        samples.pdf(101),
        samples.image("PNG", size=(400, 400))[:-60],
        b"ID3 rien d'autre",
        b"RIFF\x00\x00\x00\x00WAVE",
    ],
    ids=["vide", "exe", "html", "faux-pdf", "chiffre", "101-pages", "png-coupe", "mp3", "wav"],
)
def test_bad_files_are_refused(content):
    with pytest.raises(ValidationError):
        services.inspect(samples.upload(content, "chant.pdf"))


def test_size_limit(monkeypatch):
    monkeypatch.setitem(services.LIMITS, "pdf", 100)
    with pytest.raises(ValidationError, match="trop lourd"):
        services.inspect(samples.upload(samples.pdf()))


@pytest.mark.django_db
def test_same_content_is_stored_once_and_repaired_if_lost():
    content = samples.pdf()

    def store():
        file = samples.upload(content)
        return services.store(file, services.fingerprint(file), services.inspect(file))

    first = store()
    assert store() == first and MediaFile.objects.count() == 1
    default_storage.delete(first.storage_key)
    again = store()
    assert again == first
    with default_storage.open(again.storage_key) as f:
        assert f.read() == content


def test_text_helpers():
    assert normalize("  Cœur, GRÂCE   infinie ! ") == "coeur grace infinie"
    assert similarity("grace infinie", "grace infini") > 0.9
    assert similarity("grace infinie", "noel") == 0
