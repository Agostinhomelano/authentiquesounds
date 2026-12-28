import gzip
import json
import uuid

import pytest
import samples
from django.db import connection
from django.test.utils import CaptureQueriesContext

from contributions import services
from contributions.models import Contribution
from library.models import CatalogueState, Category, Resource, VoicePart, Work, WorkChange
from library.views import WorkChangesView
from organizations.models import Ministry

pytestmark = pytest.mark.django_db
URL = "/api/v1/works/changes/"


@pytest.fixture
def leader(make_user):
    return make_user("dirigeant@exemple.cd", role="DIRIGEANT")


@pytest.fixture
def admin(make_user):
    return make_user("admin@exemple.cd", role="ADMIN")


@pytest.fixture
def publish(leader):
    def publish(title, text="Ta grâce me porte", **data):
        content = {
            "kind": "LYRICS",
            "text": text and f"{text} {title}",
            "new_work": {"title": title},
        }
        done, _ = services.publish(
            leader, uuid.uuid4(), **{**content, "similar_choice": "DISTINCT", **data}
        )
        return done.resource

    return publish


@pytest.fixture
def ask(api):
    def ask(since=0):
        r = api.get(URL, {"since": since})
        assert r.status_code == 200, r.data
        return r.data

    return ask


def titles(data):
    return sorted(work["title"] for work in data["works"])


def test_only_what_changed_is_sent_again(publish, ask, api):
    one = publish("Grâce infinie")
    publish("Source de vie")
    first = ask()
    assert titles(first) == ["Grâce infinie", "Source de vie"]
    assert not first["more"] and not first["reset"] and first["removed"] == []
    work = one.version.work
    # Même fiche que l'adresse habituelle : le téléphone n'a qu'un format à lire.
    sent = next(w for w in first["works"] if w["id"] == str(work.pk))
    assert sent == api.get(f"/api/v1/works/{work.pk}/").data
    nothing = ask(first["seq"])
    assert nothing["works"] == [] and nothing["seq"] == first["seq"]
    work.author = "Mbuyi"
    work.save()
    after = ask(first["seq"])
    assert titles(after) == ["Grâce infinie"] and after["works"][0]["author"] == "Mbuyi"


def test_hidden_song_is_removed_then_comes_back(publish, ask, admin):
    resource = publish("Grâce infinie")
    work = str(resource.version.work_id)
    seen = ask()["seq"]
    services.change_status(resource.pk, "HIDDEN", "droits", admin)
    gone = ask(seen)
    assert gone["works"] == [] and [str(pk) for pk in gone["removed"]] == [work]
    services.change_status(resource.pk, "PUBLISHED", "accord reçu", admin)
    back = ask(gone["seq"])
    assert titles(back) == ["Grâce infinie"] and back["removed"] == []


def test_deleted_song_is_still_announced(publish, ask):
    resource = publish("Grâce infinie")
    work, seen = resource.version.work, ask()["seq"]
    pk = work.pk
    Contribution.objects.all().delete()
    Resource.objects.filter(version__work=work).delete()
    work.versions.all().delete()
    work.delete()
    assert ask(seen)["removed"] == [str(pk)]


def test_moving_a_resource_marks_both_songs(publish, ask):
    moved, other = publish("Grâce infinie"), publish("Source de vie")
    other_work = other.version.work
    seen = ask()["seq"]
    moved_from = str(moved.version.work_id)
    moved.version = other_work.versions.create(label="Lingala")
    moved.save(update_fields=["version"])
    data = ask(seen)
    assert titles(data) == ["Source de vie"] and data["removed"] == [moved_from]


def test_everything_shown_on_the_page_is_followed(publish, ask, leader, church):
    voice = VoicePart.objects.get(code="A")
    leader.sex, leader.ministry = "M", Ministry.objects.get(label="Diacre")
    leader.save()
    category = Category.objects.first()
    audio = publish(
        "Grâce infinie",
        kind="AUDIO",
        text="",
        voice=voice,
        files=[samples.upload(samples.wav())],
        new_work={"title": "Grâce infinie", "category": category},
    )
    publish("Un autre chant", new_work={"title": "Un autre chant"})
    work = audio.version.work
    work.refresh_from_db()

    def rename(item, field, value):
        return lambda: (setattr(item, field, value), item.save())

    changes = {
        "titre": rename(work, "title", "Grâce"),
        "autre titre": lambda: work.aliases.create(title="Amazing grace"),
        "version": rename(audio.version, "key_signature", "Sol majeur"),
        "interprètes": lambda: services.edit(audio.pk, leader, performers="Chorale"),
        "catégorie": rename(category, "label", "Hymnes"),
        "communauté": rename(audio.community, "name", "Cité Verte II"),
        "district": rename(audio.district, "name", "Ngafula"),
        "ministère": rename(audio.ministry, "label", "Diacre principal"),
        "fichier": lambda: audio.files.first().save(),
    }
    for name, change in changes.items():
        before = ask()
        change()
        after = ask(before["seq"])
        assert len(after["works"]) >= 1, name
        assert str(work.pk) in [w["id"] for w in after["works"]], name
        old = next(w for w in before["works"] if w["id"] == str(work.pk))
        new = next(w for w in after["works"] if w["id"] == str(work.pk))
        assert name == "fichier" or old != new, name
    seen = ask()["seq"]
    leader.nom = "Mbuyi"
    leader.save()
    # Le nom du contributeur paraît sur les deux chants.
    assert len(ask(seen)["works"]) == 2


def test_login_does_not_renumber_the_catalogue(publish, ask, api):
    publish("Grâce infinie")
    seen = ask()["seq"]
    body = {"email": "dirigeant@exemple.cd", "password": "Violon-et-basse-42"}
    assert api.post("/api/v1/auth/login/", body).status_code == 200
    assert ask()["seq"] == seen


def test_pages_cover_everything_with_a_fixed_number_of_queries(publish, ask, monkeypatch):
    monkeypatch.setattr(WorkChangesView, "page_size", 2)
    for name in ("Un", "Deux", "Trois", "Quatre", "Cinq"):
        publish(name)
    found, seq, pages = [], 0, 0
    while True:
        data = ask(seq)
        found, seq, pages = found + titles(data), data["seq"], pages + 1
        if not data["more"]:
            break
    assert sorted(found) == ["Cinq", "Deux", "Quatre", "Trois", "Un"] and pages == 3
    counts = []
    for size in (1, 5):
        monkeypatch.setattr(WorkChangesView, "page_size", size)
        with CaptureQueriesContext(connection) as queries:
            ask()
        counts.append(len(queries))
    assert counts[0] == counts[1]


def test_unknown_number_asks_for_a_reset(publish, ask, api):
    publish("Grâce infinie")
    data = ask(9_999)
    assert data["reset"] and titles(data) == ["Grâce infinie"] and data["seq"] < 9_999
    for bad in ("abc", "-1", "9" * 30):
        assert api.get(URL, {"since": bad}).status_code == 400


def test_empty_catalogue(ask):
    CatalogueState.objects.all().delete()
    assert ask() == {"seq": 0, "more": False, "reset": False, "works": [], "removed": []}


def test_draft_is_never_shown(publish, ask):
    resource = publish("Grâce infinie")
    Work.objects.create(title="Brouillon")
    resource.status = "TO_REVIEW"
    resource.save(update_fields=["status"])
    data = ask()
    assert data["works"] == [] and "Brouillon" not in str(data)


def test_numbers_are_unique_and_answer_is_compressed(publish, api):
    for name in ("Un", "Deux", "Trois"):
        publish(name, text="Ta grâce infinie " * 40)
    numbers = list(WorkChange.objects.values_list("seq", flat=True))
    assert len(set(numbers)) == 3
    assert max(numbers) == CatalogueState.objects.get().seq
    r = api.get(URL, headers={"Accept-Encoding": "gzip"})
    assert r["Content-Encoding"] == "gzip"
    assert len(json.loads(gzip.decompress(r.content))["works"]) == 3
