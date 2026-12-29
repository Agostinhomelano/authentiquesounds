"""Modifier, remplacer, supprimer et restaurer un chant."""

import pytest
import samples
from test_library import admin, leader, lyrics, send, song  # noqa: F401

from audit.models import AuditLog
from contributions.models import Removal
from library.models import Category, Resource

# ruff: noqa: F811
pytestmark = pytest.mark.django_db
API = "/api/v1/"


@pytest.fixture
def mine(leader, as_user):
    return as_user(leader)


@pytest.fixture
def other(make_user):
    return make_user("autre@exemple.cd", role="DIRIGEANT")


def edit_url(song):
    return f"{API}works/{song['work']}/edit/"


def resource_url(song):
    return f"{API}resources/{song['resource']['id']}/"


def shown(api, song):
    r = api.get(f"{API}works/{song['work']}/")
    return r.data if r.status_code == 200 else None


def replace(client, song, *contents, **data):
    data["files"] = [samples.upload(c, f"f{i}") for i, c in enumerate(contents)]
    return client.put(resource_url(song) + "files/", data, format="multipart")


def test_edit_the_song(song, mine, api):
    seq = api.get(f"{API}works/changes/?since=0").data["seq"]
    category = Category.objects.get(label="Noël")
    r = mine.patch(edit_url(song), {"title": "Grâce éternelle", "category": str(category.pk)})
    assert r.status_code == 200, r.data
    # Le téléphone le reçoit, et la recherche suit.
    [work] = api.get(f"{API}works/changes/?since={seq}").data["works"]
    assert (work["title"], work["category"], work["author"]) == (
        "Grâce éternelle", "Noël", "Mbuyi",
    )  # fmt: skip
    assert api.get(f"{API}works/?search=eternelle").data["count"] == 1
    assert mine.patch(edit_url(song), {"title": " "}).status_code == 400
    [entry] = AuditLog.objects.filter(action="edit_work")
    assert entry.before["title"] == "Grâce infinie" and entry.after["category"] == "Noël"
    # Une catégorie masquée reste, mais ne se choisit plus.
    Category.objects.filter(pk=category.pk).update(is_hidden=True)
    assert mine.patch(edit_url(song), {"category": str(category.pk)}).status_code == 200
    hidden = Category.objects.create(label="Ancienne", is_hidden=True)
    assert mine.patch(edit_url(song), {"category": str(hidden.pk)}).status_code == 400
    assert mine.patch(edit_url(song), {"category": None}, format="json").status_code == 200


def test_who_may_do_what(song, send, api, make_user, as_user, other, mine, admin):
    theirs, member = as_user(other), as_user(make_user("c@exemple.cd"))
    for client, code in ((api, 401), (member, 403), (theirs, 403)):
        assert client.patch(edit_url(song), {"title": "Pirate"}).status_code == code
        assert client.delete(edit_url(song)).status_code == code
        assert client.patch(resource_url(song), {"voice": "S"}).status_code == code
        assert client.delete(resource_url(song)).status_code == code
        assert replace(client, song, samples.wav(level=9)).status_code == code
    assert mine.get(f"{API}trash/").status_code == 403
    assert theirs.get(edit_url(song)).data == {"work": False, "resources": []}
    assert mine.get(edit_url(song)).data["work"] is True
    # Un autre dirigeant complète le chant : seul un administrateur touche au chant entier.
    added = send(samples.wav(level=2), user=other, kind="AUDIO", work=song["work"], voice="S")
    assert added.status_code == 201
    assert mine.get(edit_url(song)).data == {
        "work": False,
        "resources": [song["resource"]["id"]],
    }
    assert mine.delete(edit_url(song)).status_code == 403
    assert mine.patch(edit_url(song), {"title": "Non"}).status_code == 403
    assert theirs.delete(resource_url(added.data)).status_code == 204
    assert mine.patch(edit_url(song), {"title": "Oui"}).status_code == 200
    assert len(admin.get(edit_url(song)).data["resources"]) == 1


def test_correct_a_voice(song, send, mine, api):
    r = mine.patch(resource_url(song), {"voice": "S1"})
    assert r.status_code == 200 and r.data["voice"] == "S1"
    assert shown(api, song)["audio"] == ["S1"]
    r = mine.patch(resource_url(song), {"voice": None}, format="json")
    assert r.data["scope"] == "FULL" and shown(api, song)["audio"] == ["FULL"]
    assert mine.patch(resource_url(song), {"voice": "ZZ"}).status_code == 400
    # Le même fichier ne peut pas être deux fois à la même place.
    twin = send(
        samples.wav(), kind="AUDIO", work=song["work"], voice="T", similar_choice="DISTINCT"
    )
    assert twin.status_code == 201, twin.data
    r = mine.patch(resource_url(song), {"voice": "T"})
    assert r.status_code == 409 and r.data["code"] == "already_published"
    words = lyrics(send, work=song["work"]).data
    assert mine.patch(resource_url(words), {"voice": "S"}).status_code == 400
    entries = AuditLog.objects.filter(action="edit").order_by("created_at")
    assert [(e.before, e.after) for e in entries] == [
        ({"voice": "A"}, {"voice": "S1"}),
        ({"voice": "S1"}, {"voice": None}),
    ]


def test_replace_a_wrong_file(song, send, mine, api):
    good = samples.wav(seconds=3, level=4)
    r = replace(mine, song, good)
    assert r.status_code == 200, r.data
    [file] = shown(api, song)["versions"][0]["resources"][0]["files"]
    assert file["duration_ms"] == 3000 and file["sha256"] != song["resource"]["files"][0]["sha256"]
    assert b"".join(api.get(file["url"]).streaming_content) == good
    assert replace(mine, song, samples.pdf()).status_code == 400
    assert replace(mine, song, b"rien").status_code == 400
    assert replace(mine, song).status_code == 400
    # Renvoyer le même fichier ne change rien.
    assert replace(mine, song, good).status_code == 200
    assert AuditLog.objects.filter(action="replace_files").count() == 1
    # Le fichier d'un autre chant : on demande d'abord.
    send(samples.wav(level=7), kind="AUDIO", title="Autre chant")
    r = replace(mine, song, samples.wav(level=7))
    assert r.status_code == 409 and r.data["matches"][0]["title"] == "Autre chant"
    r = replace(mine, song, samples.wav(level=7), similar_choice="DISTINCT")
    assert r.status_code == 200
    words = lyrics(send, work=song["work"]).data
    assert replace(mine, words, samples.pdf()).status_code == 400


def test_replace_a_score_and_its_picture(song, send, mine, api):
    score = send(samples.pdf(), samples.pdf(2), kind="SCORE", work=song["work"]).data
    before = shown(api, song)["cover"]
    r = replace(mine, score, samples.image(color="blue"))
    assert r.status_code == 200 and len(r.data["files"]) == 1
    assert shown(api, song)["cover"] not in ("", before)


def test_remove_then_restore_one_voice(song, send, mine, admin, api):
    lyrics(send, work=song["work"])
    assert mine.delete(resource_url(song)).status_code == 204
    assert shown(api, song)["audio"] == [] and shown(api, song)["has_lyrics"]
    assert api.get(song["resource"]["files"][0]["url"]).status_code == 404
    assert mine.delete(resource_url(song)).status_code == 400
    assert mine.patch(resource_url(song), {"voice": "S"}).status_code == 400
    [item] = admin.get(f"{API}trash/").data["results"]
    assert (item["title"], item["kind"], item["voice_label"], item["removed_by"]) == (
        "Grâce infinie", "AUDIO", "Alto", "Esther Kabongo",
    )  # fmt: skip
    # On ne contourne pas la corbeille par le statut.
    body = {"status": "PUBLISHED", "reason": "Retour"}
    assert admin.post(resource_url(song) + "status/", body).status_code == 400
    url = f"{API}trash/{item['id']}/restore/"
    assert mine.post(url).status_code == 403
    for _ in range(2):
        assert admin.post(url).status_code == 200
    assert shown(api, song)["audio"] == ["A"]
    assert admin.get(f"{API}trash/").data["count"] == 0
    assert mine.delete(resource_url(song)).status_code == 204  # et de nouveau


def test_remove_then_restore_a_song(song, send, mine, admin, api):
    words, score = lyrics(send, work=song["work"]).data, samples.pdf()
    score = send(score, kind="SCORE", work=song["work"]).data
    cover = shown(api, song)["cover"]
    hide = {"status": "HIDDEN", "reason": "Fautes"}
    admin.post(resource_url(words) + "status/", hide)
    mine.delete(resource_url(song))
    seq = api.get(f"{API}works/changes/?since=0").data["seq"]
    for _ in range(2):
        assert mine.delete(edit_url(song)).status_code == 204
    assert api.get(f"{API}works/changes/?since={seq}").data["removed"] == [score["work"]]
    assert Removal.objects.count() == 2 and api.get(f"{API}works/").data["count"] == 0
    # Rien ne s'ajoute à un chant supprimé, et son titre redevient libre.
    r = lyrics(send, work=song["work"], text="Encore")
    assert r.status_code == 409 and r.data["code"] == "in_trash"
    assert admin.patch(edit_url(song), {"title": "X"}).status_code == 409
    whole, one = admin.get(f"{API}trash/").data["results"]
    assert whole["kind"] is None and one["kind"] == "AUDIO"
    # Le chant d'abord, sa voix ensuite.
    assert admin.post(f"{API}trash/{one['id']}/restore/").status_code == 409
    assert admin.post(f"{API}trash/{whole['id']}/restore/").status_code == 200
    work = shown(api, song)
    assert work["score"] == ["FULL"] and work["audio"] == [] and work["cover"] == cover
    assert not work["has_lyrics"]  # masquées avant, masquées après
    assert Resource.objects.get(pk=words["resource"]["id"]).status == "HIDDEN"
    assert admin.post(f"{API}trash/{one['id']}/restore/").status_code == 200
    assert shown(api, song)["audio"] == ["A"]


def test_restore_never_makes_a_second_copy(song, send, mine, admin):
    first = lyrics(send, work=song["work"]).data
    mine.delete(resource_url(first))
    assert lyrics(send, work=song["work"], text="Texte juste").status_code == 201
    [item] = admin.get(f"{API}trash/").data["results"]
    url = f"{API}trash/{item['id']}/restore/"
    r = admin.post(url)
    assert r.status_code == 409 and r.data["code"] == "lyrics_exist"
    # Refusé en entier : toujours dans la corbeille.
    assert admin.get(f"{API}trash/").data["count"] == 1


def test_removed_content_leaves_the_moderation_lists(song, send, make_user, as_user, admin):
    member = as_user(make_user("c@exemple.cd"))
    member.post(resource_url(song) + "report/", {"reason": "Son coupé"})
    unsure = send(
        samples.wav(level=3), kind="AUDIO", title="Grace infinie", similar_choice="UNSURE"
    ).data
    [duplicate] = admin.get(f"{API}duplicates/").data["results"]
    assert admin.get(f"{API}reports/").data["count"] == 1
    for item in (song, unsure):
        assert admin.delete(edit_url(item)).status_code == 204
    assert admin.get(f"{API}reports/").data["count"] == 0
    assert admin.get(f"{API}duplicates/").data["count"] == 0
    url = f"{API}duplicates/{duplicate['id']}/decide/"
    assert admin.post(url, {"decision": "DISTINCT"}).status_code == 400
    for item in admin.get(f"{API}trash/").data["results"]:
        assert admin.post(f"{API}trash/{item['id']}/restore/").status_code == 200
    assert admin.get(f"{API}duplicates/").data["count"] == 1
    assert admin.get(f"{API}reports/").data["count"] == 1
    assert admin.post(url, {"decision": "DISTINCT"}).status_code == 200
