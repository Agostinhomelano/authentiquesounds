import uuid

import pytest

from library.models import Kind, Resource, Status, Work, WorkVersion
from playlists.models import SongList

pytestmark = pytest.mark.django_db
URL = "/api/v1/lists/"


@pytest.fixture
def leader(make_user):
    return make_user("dirigeant@exemple.cd", role="DIRIGEANT")


@pytest.fixture
def songs(leader):
    def song(title):
        version = WorkVersion.objects.create(work=Work.objects.create(title=title))
        Resource.objects.create(
            version=version,
            kind=Kind.LYRICS,
            text="La",
            contributor=leader,
            status=Status.PUBLISHED,
        )
        return str(version.work_id)

    return [song(f"Chant {i}") for i in range(3)]


def test_member_keeps_a_private_playlist(as_user, make_user, songs, api):
    esther = as_user(make_user("esther@exemple.cd"))
    r = esther.post(URL, {"title": "Je prépare", "works": songs[:2]}, format="json")
    assert r.status_code == 201, r.data
    assert r.data["works"] == songs[:2] and r.data["mine"] and r.data["kind"] == "PLAYLIST"
    one = f"{URL}{r.data['id']}/"

    for _ in range(2):  # recommencer après une coupure ne double pas
        r = esther.put(f"{one}works/{songs[2]}/")
        assert r.status_code == 200 and r.data["works"] == songs
    assert esther.delete(f"{one}works/{songs[0]}/").data["works"] == songs[1:]
    r = esther.patch(one, {"title": "Prêts", "works": songs[::-1]}, format="json")
    assert r.data["title"] == "Prêts" and r.data["works"] == songs[::-1]
    assert esther.get(URL).data[0]["works"] == songs[::-1]

    other = as_user(make_user("autre@exemple.cd"))
    assert other.get(URL).data == [] and other.get(one).status_code == 404
    assert other.patch(one, {"title": "X"}).status_code == 404
    assert other.put(f"{one}works/{songs[0]}/").status_code == 404
    assert other.delete(one).status_code == 404
    assert api.get(URL).status_code == 401
    assert esther.delete(one).status_code == 204 and SongList.objects.count() == 0


def test_leader_shares_an_activity(as_user, make_user, leader, songs):
    concert = {"kind": "ACTIVITY", "title": "Concert", "date": "2027-01-03", "works": songs}
    esther = as_user(make_user("esther@exemple.cd"))
    # Un choriste a ses activités, mais ne les impose pas à tous.
    assert esther.post(URL, concert, format="json").status_code == 201
    assert esther.post(URL, {**concert, "is_shared": True}, format="json").status_code == 400
    boss = as_user(leader)
    one = boss.post(URL, {**concert, "is_shared": True}, format="json").data
    shared = [row for row in esther.get(URL).data if not row["mine"]]
    assert [row["id"] for row in shared] == [one["id"]]
    assert shared[0]["owner"] == "Esther Kabongo" and shared[0]["works"] == songs
    assert esther.patch(f"{URL}{one['id']}/", {"title": "X"}).status_code == 404
    assert esther.put(f"{URL}{one['id']}/works/{songs[0]}/").status_code == 404
    boss.patch(f"{URL}{one['id']}/", {"is_shared": False}, format="json")
    assert all(row["mine"] for row in esther.get(URL).data)


@pytest.mark.parametrize(
    "change",
    [
        {"title": ""},
        {"date": "2027-01-03"},
        {"is_shared": True},
        {"works": [str(uuid.uuid4())]},
        {"kind": "X"},
    ],
)
def test_incoherent_lists(as_user, leader, change):
    r = as_user(leader).post(URL, {"title": "Ma liste", **change}, format="json")
    assert r.status_code == 400 and SongList.objects.count() == 0


def test_same_song_once(as_user, leader, songs):
    r = as_user(leader).post(URL, {"title": "L", "works": [songs[0]] * 2}, format="json")
    assert r.status_code == 400


HEART = "/api/v1/favorites/"


def test_favorites_show_the_last_loved_song_first(as_user, make_user, songs, api):
    esther = as_user(make_user("esther@exemple.cd"))
    for song in (songs[0], songs[1], songs[0]):
        assert esther.put(f"{HEART}{song}/").status_code == 200
    [row] = esther.get(URL).data
    assert (row["kind"], row["title"]) == ("FAVORITE", "Favoris")
    assert row["works"] == [songs[1], songs[0]]
    assert esther.delete(f"{HEART}{songs[1]}/").data["works"] == [songs[0]]
    assert as_user(make_user("autre@exemple.cd")).get(URL).data == []
    assert api.put(f"{HEART}{songs[0]}/").status_code == 401


def test_favorites_are_not_an_ordinary_list(as_user, make_user, songs):
    esther = as_user(make_user("esther@exemple.cd"))
    assert esther.put(f"{HEART}{uuid.uuid4()}/").status_code == 404
    esther.put(f"{HEART}{songs[0]}/")
    one = f"{URL}{SongList.objects.get().pk}/"
    assert esther.patch(one, {"title": "Autre"}).status_code == 404
    assert esther.delete(one).status_code == 404
    assert esther.post(URL, {"title": "Favoris", "kind": "FAVORITE"}).status_code == 400


def test_the_same_list_sent_twice_is_made_once(as_user, make_user, songs):
    esther, other = as_user(make_user("esther@exemple.cd")), as_user(make_user("autre@exemple.cd"))
    key = str(uuid.uuid4())
    body = {"id": key, "title": "Culte", "works": songs[:1]}
    first, again = (esther.post(URL, body, format="json") for _ in range(2))
    assert first.status_code == again.status_code == 201
    assert first.data == again.data and first.data["id"] == key
    assert SongList.objects.count() == 1
    assert other.post(URL, body, format="json").status_code == 400
    # Le numéro ne change plus.
    moved = esther.patch(f"{URL}{key}/", {"id": str(uuid.uuid4()), "title": "X"}, format="json")
    assert moved.data["id"] == key and moved.data["title"] == "X"
    assert esther.post(URL, {"title": "Sans numéro"}, format="json").status_code == 201
