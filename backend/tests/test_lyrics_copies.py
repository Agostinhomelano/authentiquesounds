import pytest
from test_library import admin, leader, lyrics, send, song  # noqa: F401

from audit.models import AuditLog
from contributions.models import LyricsCopy

pytestmark = pytest.mark.django_db
API = "/api/v1/"


@pytest.fixture
def words(send):  # noqa: F811
    r = lyrics(send, title="Ma prière")
    return r.data["resource"]["id"], r.data["work"]


def mine_url(api, work):
    [version] = api.get(f"{API}works/{work}/").data["versions"]
    return f"{API}versions/{version['id']}/lyrics/mine/"


def shown(api, work):
    [version] = api.get(f"{API}works/{work}/").data["versions"]
    return version["resources"][0]["text"]


def test_own_copy_changes_nothing_for_others(words, api, as_user, make_user, admin):  # noqa: F811
    resource, work = words
    esther = as_user(make_user("esther@exemple.cd"))
    url = mine_url(api, work)
    before = shown(api, work)
    for text in ("Ma version", "Ma version 2"):
        assert esther.put(url, {"text": text}).status_code == 200
    mine = esther.get(f"{API}lyrics/mine/").data
    assert [c["text"] for c in mine["copies"]] == ["Ma version 2"] and mine["editable"] == []
    assert shown(api, work) == before
    other = as_user(make_user("autre@exemple.cd"))
    assert other.get(f"{API}lyrics/mine/").data["copies"] == []
    assert other.delete(url).status_code == 204 and LyricsCopy.objects.count() == 1
    assert esther.put(url, {"text": " "}).status_code == 400
    assert api.put(url, {"text": "X"}).status_code == 401
    # Un choriste ne corrige pas pour tous et ne voit pas les copies des autres.
    assert esther.patch(f"{API}resources/{resource}/", {"text": "X"}).status_code == 403
    [copy] = admin.get(f"{API}lyrics/copies/").data["results"]
    assert copy["member"] == "Esther Kabongo" and copy["title"] == "Ma prière"
    assert copy["text"] == "Ma version 2" and copy["original"] == before
    one = f"{API}lyrics/copies/{copy['id']}/"
    for client in (esther, other):
        assert client.get(f"{API}lyrics/copies/").status_code == 403
        assert client.delete(one).status_code == 403
        assert client.post(f"{one}publish/").status_code == 403
    assert admin.patch(one, {"text": "Revu"}).status_code == 200
    assert esther.get(f"{API}lyrics/mine/").data["copies"][0]["text"] == "Revu"
    assert admin.delete(one).status_code == 204 and not LyricsCopy.objects.exists()
    assert AuditLog.objects.filter(action__in=["edit_copy", "delete_copy"]).count() == 2


def test_admin_sees_and_undoes(words, api, as_user, make_user, leader, admin):  # noqa: F811
    resource, work = words
    before, author = shown(api, work), as_user(leader)
    assert [str(pk) for pk in author.get(f"{API}lyrics/mine/").data["editable"]] == [resource]
    other = make_user("chef@exemple.cd", role="DIRIGEANT")
    assert as_user(other).get(f"{API}lyrics/mine/").data["editable"] == []
    assert as_user(other).patch(f"{API}resources/{resource}/", {"text": "X"}).status_code == 403
    for text in ("Un", "Deux"):
        assert author.patch(f"{API}resources/{resource}/", {"text": text}).status_code == 200
    author.patch(f"{API}resources/{resource}/", {"language": "Lingala"})
    edits = f"{API}lyrics/edits/"
    assert author.get(edits).status_code == 403
    last, first = admin.get(edits).data["results"]
    assert (last["before"], last["after"]) == ({"text": "Un"}, {"text": "Deux"})
    assert last["title"] == "Ma prière" and last["member"] == "Esther Kabongo"
    assert last["is_current"] and not first["is_current"]
    assert author.post(f"{edits}{last['id']}/undo/").status_code == 403
    assert admin.post(f"{edits}{first['id']}/undo/").status_code == 400
    assert admin.post(f"{edits}{last['id']}/undo/").status_code == 200
    assert admin.post(f"{edits}{first['id']}/undo/").status_code == 200
    assert shown(api, work) == before


def test_copy_becomes_the_text_of_all(words, api, as_user, make_user, admin):  # noqa: F811
    resource, work = words
    esther = as_user(make_user("esther@exemple.cd"))
    esther.put(mine_url(api, work), {"text": "Mieux", "translation": "B"})
    [copy] = admin.get(f"{API}lyrics/copies/").data["results"]
    assert admin.post(f"{API}lyrics/copies/{copy['id']}/publish/").status_code == 200
    assert shown(api, work) == "Mieux" and not LyricsCopy.objects.exists()
    assert len(admin.get(f"{API}lyrics/edits/").data["results"]) == 1


def test_words_for_a_song_without_lyrics(song, api, as_user, make_user, admin):  # noqa: F811
    work = song["work"]
    esther = as_user(make_user("esther@exemple.cd"))
    assert esther.put(mine_url(api, work), {"text": "Mes mots"}).status_code == 200
    assert not api.get(f"{API}works/{work}/").data["has_lyrics"]
    [copy] = admin.get(f"{API}lyrics/copies/").data["results"]
    assert copy["original"] == "" and copy["text"] == "Mes mots"
    assert admin.post(f"{API}lyrics/copies/{copy['id']}/publish/").status_code == 200
    found = api.get(f"{API}works/{work}/").data
    assert found["has_lyrics"] and not LyricsCopy.objects.exists()


def test_leader_adds_words_for_all(song, api, as_user, leader, admin):  # noqa: F811
    """L'envoi exact de l'application : sans fichier, dans un chant déjà choisi."""
    [version] = api.get(f"{API}works/{song['work']}/").data["versions"]
    data = {
        "kind": "LYRICS", "work": song["work"], "version": version["id"],
        "text": "Pour nous tous", "translation": "", "similar_choice": "DISTINCT",
    }  # fmt: skip
    key = {"HTTP_IDEMPOTENCY_KEY": "7d0f2a53-52a5-4c1b-9d0f-1f2f3a4b5c6d"}
    author = as_user(leader)
    for status in (201, 200):
        sent = author.post(f"{API}contributions/", data, format="multipart", **key)
        assert sent.status_code == status, sent.data
    found = api.get(f"{API}works/{song['work']}/").data
    assert found["has_lyrics"] and not LyricsCopy.objects.exists()
