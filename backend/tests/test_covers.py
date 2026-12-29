import io

import pytest
import samples
from PIL import Image
from test_library import admin, leader, send, song  # noqa: F401

from audit.models import AuditLog
from library.models import Work

pytestmark = pytest.mark.django_db
API = "/api/v1/"


def picture(api, work):
    url = api.get(f"{API}works/{work}/").data["cover"]
    if not url:
        return None
    r = api.get(url)
    assert r.status_code == 200 and r["Content-Type"] == "image/jpeg"
    return Image.open(io.BytesIO(b"".join(r.streaming_content)))


def put(client, work, content):
    file = {"file": samples.upload(content, "photo.jpg")}
    return client.put(f"{API}works/{work}/cover/edit/", file, format="multipart")


def test_score_gives_the_default_picture(send, song, api, admin):  # noqa: F811
    work = song["work"]
    assert picture(api, work) is None and api.get(f"{API}works/{work}/cover/").status_code == 404
    seq = api.get(f"{API}works/changes/?since=0").data["seq"]
    score = send(samples.pdf(2), kind="SCORE", work=work).data["resource"]["id"]
    assert picture(api, work).size == (640, 640)
    assert api.get(f"{API}works/changes/?since={seq}").data["works"][0]["cover"]
    # La partition est retirée : son image aussi.
    body = {"status": "HIDDEN", "reason": "Essai"}
    assert admin.post(f"{API}resources/{score}/status/", body).status_code == 200
    assert picture(api, work) is None


def test_chosen_picture_wins_then_goes(send, song, api, leader, as_user):  # noqa: F811
    work, mine = song["work"], as_user(leader)
    exif = Image.Exif()
    exif[0x010F] = "TelephoneSecret"
    out = io.BytesIO()
    Image.new("RGB", (900, 500), "red").save(out, "JPEG", exif=exif)
    assert put(mine, work, out.getvalue()).status_code == 204
    chosen = picture(api, work)
    assert chosen.size == (640, 640) and chosen.getpixel((5, 5))[0] > 200
    assert not chosen.getexif()
    first = api.get(f"{API}works/{work}/").data["cover"]
    send(samples.image(color="blue"), kind="SCORE", work=work)
    assert api.get(f"{API}works/{work}/").data["cover"] == first
    assert mine.delete(f"{API}works/{work}/cover/edit/").status_code == 204
    assert picture(api, work).getpixel((5, 5))[2] > 200  # la partition revient
    assert AuditLog.objects.filter(action="cover").count() == 2


def test_who_may_change_it(song, api, make_user, as_user, admin, leader):  # noqa: F811
    work, red = song["work"], samples.image(color="red")
    assert put(api, work, red).status_code == 401
    assert put(as_user(make_user("c@exemple.cd")), work, red).status_code == 403
    other = make_user("autre@exemple.cd", role="DIRIGEANT")
    assert put(as_user(other), work, red).status_code == 403
    assert Work.objects.get(pk=work).cover is None
    assert put(as_user(leader), work, samples.wav()).status_code == 400
    assert put(as_user(leader), work, b"\xff\xd8\xff abime").status_code == 400
    assert put(admin, work, red).status_code == 204
