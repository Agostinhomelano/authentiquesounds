import pytest
from test_library import admin, leader, lyrics, send, song  # noqa: F401

pytestmark = pytest.mark.django_db
API = "/api/v1/"


def test_timed_lyrics(song, send, api, as_user, make_user, leader, admin):  # noqa: F811
    words = lyrics(send, work=song["work"]).data["resource"]["id"]
    audio = song["resource"]["id"]
    url = f"{API}resources/{audio}/"
    cues = {"lines": 2, "at": [[0, 0], [1500, 1], [4000, 0]]}
    author = as_user(leader)

    def shown():
        [version] = api.get(f"{API}works/{song['work']}/").data["versions"]
        return next(r["cues"] for r in version["resources"] if r["id"] == audio)

    assert shown() == {}
    seq = api.get(f"{API}works/changes/").data["seq"]
    r = author.patch(url, {"cues": cues}, format="json")
    assert r.status_code == 200, r.data
    # Tous les téléphones reçoivent le changement.
    assert shown() == cues and api.get(f"{API}works/changes/").data["seq"] > seq
    for wrong in (
        {"lines": 2, "at": []},
        {"lines": 2, "at": [[5, 0], [5, 1]]},
        {"lines": 2, "at": [[9, 0], [5, 1]]},
        {"lines": 2, "at": [[5, 2]]},
        {"lines": 2, "at": [[-1, 0]]},
        {"lines": 2, "at": [[1]]},
        {"at": [[1, 0]]},
    ):
        assert author.patch(url, {"cues": wrong}, format="json").status_code == 400, wrong
    text = f"{API}resources/{words}/"
    assert author.patch(text, {"cues": cues}, format="json").status_code == 400
    esther = as_user(make_user("esther@exemple.cd"))
    assert esther.patch(url, {"cues": cues}, format="json").status_code == 403
    assert api.patch(url, {"cues": cues}, format="json").status_code == 401
    assert admin.patch(url, {"cues": cues}, format="json").status_code == 200
    assert shown() == cues
