"""Demandes de dirigeant, sous-administrateur et photo de profil."""

import io
import uuid

import pytest
from django.core.files.storage import default_storage
from PIL import Image

from accounts import services
from accounts.models import LeaderRequest, RoleChange, User
from media.models import MediaFile
from organizations.models import Community, Flock

from . import samples
from .conftest import last_code

pytestmark = pytest.mark.django_db
API = "/api/v1/"
MINE = f"{API}me/leader-request/"
LIST = f"{API}leader-requests/"


def role_url(user):
    return f"{API}users/{user.pk}/role/"


@pytest.fixture
def boss(make_user):
    return make_user("admin@exemple.cd", role="ADMIN")


@pytest.fixture
def leader(make_user, boss):
    def make(email, level="COMMUNITY", **extra):
        user = make_user(email, **extra)
        return services.change_role(user.pk, "DIRIGEANT", "essai", boss, level)

    return make


@pytest.fixture
def asked(make_user, as_user):
    """Une demande en attente."""

    def make(email="demande@exemple.cd", **extra):
        user = make_user(email, **extra)
        r = as_user(user).post(MINE, {"message": "Je dirige les répétitions"})
        assert r.status_code == 200, r.data
        return user.leader_requests.get()

    return make


def seen(client):
    return [row["id"] for row in client.get(LIST).data["results"]]


def answer(client, request, verb="accept", **data):
    return client.post(f"{LIST}{request.pk}/{verb}/", data).status_code


def test_ask_once_then_cancel(make_user, as_user, api):
    user = make_user("a@exemple.cd")
    client = as_user(user)
    assert api.post(MINE).status_code == 401
    assert client.get(MINE).data is None
    assert client.post(MINE).data["status"] == "PENDING"
    client.post(MINE)
    assert LeaderRequest.objects.count() == 1
    user.refresh_from_db()
    assert user.role == "CHORISTE"
    assert client.delete(MINE).status_code == 204
    assert client.get(MINE).data["status"] == "CANCELLED"
    # Le statut ne s'écrit pas.
    assert client.post(MINE, {"status": "ACCEPTED"}).data["status"] == "PENDING"


def test_who_cannot_ask(make_user, as_user, leader):
    for user in (leader("d@exemple.cd"), make_user("x@exemple.cd", community=None)):
        assert as_user(user).post(MINE).status_code == 400


def test_request_reaches_the_right_leaders(leader, asked, as_user, make_user, church, boss):
    flock = Flock.objects.create(name="Sud", district=church["ngafula"])
    south = Community.objects.create(name="Kimwenza", district=church["ngafula"], flock=flock)
    far = Community.objects.create(name="Terminus", district=church["lemba"])
    request = asked()
    allowed = [
        leader("communaute@exemple.cd"),
        leader("bergerie@exemple.cd", "FLOCK"),
        leader("district@exemple.cd", "DISTRICT", community=south),
        make_user("sous@exemple.cd", role="SOUS_ADMIN"),
        boss,
    ]
    refused = [
        leader("autre@exemple.cd", community=south),
        leader("autre-bergerie@exemple.cd", "FLOCK", community=south),
        leader("loin@exemple.cd", "DISTRICT", community=far),
        make_user("sans-niveau@exemple.cd", role="DIRIGEANT"),
    ]
    for user in allowed:
        [row] = as_user(user).get(LIST).data["results"]
        assert row["name"] == "Esther Kabongo" and row["message"] == "Je dirige les répétitions"
        assert "email" not in row and "phone" not in row
        person = as_user(user).get(f"{LIST}{request.pk}/").data["user"]
        assert (person["email"], person["phone"]) == (request.user.email, request.user.phone)
        assert person["community"]["field"] == "Kinshasa" and person["created_at"]
        assert "role" not in person and "password" not in person
    for user in refused:
        assert as_user(user).get(f"{LIST}{request.pk}/").status_code == 404
        assert seen(as_user(user)) == []
        assert answer(as_user(user), request) == 404
        assert answer(as_user(user), request, "refuse") == 404
    choriste = as_user(make_user("c@exemple.cd"))
    assert choriste.get(LIST).status_code == 403 and answer(choriste, request) == 403
    assert choriste.get(f"{LIST}{request.pk}/").status_code == 403
    assert as_user(request.user).get(f"{LIST}{request.pk}/").status_code == 403
    assert answer(as_user(request.user), request) == 403
    assert request.user.role == "CHORISTE"


def test_full_sheet_closes_with_the_answer(leader, asked, as_user):
    first, client = asked(), as_user(leader("d@exemple.cd"))
    assert client.get(f"{LIST}{first.pk}/").data["past"] == []
    assert answer(client, first, "refuse", reason="Pas encore") == 204
    assert client.get(f"{LIST}{first.pk}/").status_code == 404
    again = services.leaders.ask(first.user)
    [past] = client.get(f"{LIST}{again.pk}/").data["past"]
    assert (past["status"], past["reason"]) == ("REFUSED", "Pas encore")


def test_abandoned_request_disappears(leader, asked, as_user):
    request, client = asked(), as_user(leader("d@exemple.cd"))
    assert as_user(request.user).delete(MINE).status_code == 204
    assert seen(client) == [] and answer(client, request) == 400
    assert client.get(f"{LIST}{request.pk}/").status_code == 404
    request.refresh_from_db()
    assert (request.status, request.message) == ("CANCELLED", "")
    # Une nouvelle demande ne parle pas de celle qu'on a abandonnée.
    again = services.leaders.ask(request.user)
    assert client.get(f"{LIST}{again.pk}/").data["past"] == []


def test_accept_gives_the_role_once(leader, asked, as_user, church):
    request, client = asked(), as_user(leader("d@exemple.cd"))
    assert answer(client, request) == 204
    assert answer(client, request) == 400 and answer(client, request, "refuse") == 400
    user = User.objects.get(pk=request.user_id)
    assert (user.role, user.level, user.led_community) == (
        "DIRIGEANT", "COMMUNITY", church["community"],
    )  # fmt: skip
    change = RoleChange.objects.get(user=user)
    assert change.changed_by.email == "d@exemple.cd" and change.reason == "Demande acceptée"
    me = as_user(user).get(f"{API}me/").data
    assert me["level"] == "COMMUNITY" and me["leads"] == "Cité Verte"


def test_refuse_with_a_reason_then_ask_again(leader, asked, as_user):
    request, client = asked(), as_user(leader("d@exemple.cd"))
    assert answer(client, request, "refuse", reason="Parlons-en dimanche") == 204
    mine = as_user(request.user)
    assert mine.get(MINE).data["reason"] == "Parlons-en dimanche"
    assert mine.get(f"{API}me/").data["role"] == "CHORISTE"
    assert mine.post(MINE).data["status"] == "PENDING"


def test_moving_house_gives_no_right_elsewhere(leader, asked, as_user, church):
    """Un dirigeant qui change sa communauté dans son profil garde son ancien périmètre."""
    far = Community.objects.create(name="Terminus", district=church["lemba"])
    user = leader("d@exemple.cd", "DISTRICT")
    there = asked("loin@exemple.cd", community=far)
    client = as_user(user)
    body = {"community": str(far.pk), "level": "DISTRICT", "role": "ADMIN"}
    assert client.patch(f"{API}me/", body).status_code == 200
    user.refresh_from_db()
    assert user.community == far and user.role == "DIRIGEANT"
    assert seen(as_user(user)) == [] and answer(as_user(user), there) == 404


def test_leader_cannot_name_anyone_directly(leader, make_user, as_user):
    client = as_user(leader("d@exemple.cd", "DISTRICT"))
    body = {"role": "DIRIGEANT", "reason": "essai"}
    assert client.post(role_url(make_user("c@exemple.cd")), body).status_code == 403


def test_blocked_or_unconfirmed_member_is_not_shown(asked, as_user, boss):
    request = asked()
    User.objects.filter(pk=request.user_id).update(is_active=False)
    assert seen(as_user(boss)) == [] and answer(as_user(boss), request) == 404


def test_ask_while_signing_up(api, signup, as_user, boss):
    r = api.post(f"{API}auth/register/", signup(leader_request=True, role="DIRIGEANT"))
    assert r.status_code == 202, r.data
    assert seen(as_user(boss)) == []  # pas avant l'e-mail confirmé
    code = {"challenge_id": r.data["challenge_id"], "code": last_code()}
    assert api.post(f"{API}auth/verify-email/", code).status_code == 200
    user = User.objects.get(email="esther@exemple.cd")
    assert user.role == "CHORISTE" and len(seen(as_user(boss))) == 1


def test_levels(make_user, as_user, boss, church):
    client = as_user(boss)
    alone = Community.objects.create(name="Kimwenza", district=church["ngafula"])
    target = make_user("c@exemple.cd", community=alone)
    body = {"role": "DIRIGEANT", "reason": "essai"}
    assert client.post(role_url(target), {**body, "level": "FLOCK"}).status_code == 400
    r = client.post(role_url(target), body)
    assert (r.data["level"], r.data["leads"]) == ("COMMUNITY", "Kimwenza")
    assert client.post(role_url(target), body).status_code == 400
    r = client.post(role_url(target), {**body, "level": "DISTRICT"})
    assert r.data["leads"] == "Mont Ngafula" and r.data["role_changes"][0]["level"] == "DISTRICT"
    r = client.post(role_url(target), {"role": "CHORISTE", "reason": "essai"})
    assert (r.data["level"], r.data["leads"]) == ("", None)


def test_naming_directly_closes_the_request(asked, as_user, boss):
    request = asked()
    body = {"role": "DIRIGEANT", "reason": "essai"}
    assert as_user(boss).post(role_url(request.user), body).status_code == 200
    request.refresh_from_db()
    assert request.status == "ACCEPTED" and seen(as_user(boss)) == []


class TestSubAdministrator:
    @pytest.fixture
    def sub(self, make_user):
        return make_user("sous@exemple.cd", role="SOUS_ADMIN")

    def test_same_rights_on_songs_structures_and_members(self, sub, as_user, make_user):
        client = as_user(sub)
        for path in ("users/", "trash/", "reports/", "duplicates/", "lyrics/edits/"):
            assert client.get(f"{API}{path}").status_code == 200, path
        assert client.post(f"{API}fields/", {"name": "Matadi"}).status_code == 201
        target = make_user("c@exemple.cd")
        for role in ("DIRIGEANT", "CHORISTE"):
            r = client.post(role_url(target), {"role": role, "reason": "essai"})
            assert r.status_code == 200, r.data

    def test_cannot_touch_administrators(self, sub, as_user, make_user, boss):
        client, target = as_user(sub), make_user("c@exemple.cd")
        for user, role in [
            (target, "ADMIN"),
            (target, "SOUS_ADMIN"),
            (sub, "ADMIN"),
            (boss, "CHORISTE"),
            (make_user("s2@exemple.cd", role="SOUS_ADMIN"), "CHORISTE"),
        ]:
            r = client.post(role_url(user), {"role": role, "reason": "essai"})
            assert r.status_code == 403, (user, role)
        assert not RoleChange.objects.exists()

    def test_django_admin_stays_closed(self, sub, client):
        client.force_login(sub)
        assert client.get("/admin/accounts/user/").status_code == 302

    def test_is_not_the_last_administrator(self, sub, boss, as_user):
        body = {"role": "SOUS_ADMIN", "reason": "essai"}
        assert as_user(boss).post(role_url(boss), body).status_code == 400

    def test_named_by_the_main_administrator(self, boss, as_user, make_user):
        target = make_user("c@exemple.cd")
        r = as_user(boss).post(role_url(target), {"role": "SOUS_ADMIN", "reason": "essai"})
        assert r.status_code == 200 and r.data["role"] == "SOUS_ADMIN"


class TestPhoto:
    def put(self, client, content=None):
        file = samples.upload(content or samples.image("JPEG", "red", (300, 400)), "moi.jpg")
        return client.put(f"{API}me/photo/", {"file": file}, format="multipart")

    def test_choose_see_and_remove(self, make_user, as_user, api):
        user = make_user("a@exemple.cd")
        client = as_user(user)
        assert client.get(f"{API}me/").data["photo"] is None
        url = self.put(client).data["photo"]
        other = as_user(make_user("b@exemple.cd"))
        r = other.get(url)
        assert r["Content-Type"] == "image/jpeg"
        assert Image.open(io.BytesIO(b"".join(r.streaming_content))).size == (640, 640)
        assert api.get(url).status_code == 401
        assert client.delete(f"{API}me/photo/").data["photo"] is None
        assert other.get(url).status_code == 404

    def test_old_photo_leaves_the_disk(
        self, make_user, as_user, django_capture_on_commit_callbacks
    ):
        client = as_user(make_user("a@exemple.cd"))
        self.put(client)
        key = MediaFile.objects.get().storage_key
        with django_capture_on_commit_callbacks(execute=True):
            self.put(client, samples.image("PNG", "blue"))
        assert MediaFile.objects.count() == 1 and not default_storage.exists(key)

    def test_same_picture_used_elsewhere_stays(
        self, make_user, as_user, django_capture_on_commit_callbacks
    ):
        clients = [as_user(make_user(f"{n}@exemple.cd")) for n in "ab"]
        urls = [self.put(client).data["photo"] for client in clients]
        with django_capture_on_commit_callbacks(execute=True):
            clients[0].delete(f"{API}me/photo/")
        assert clients[0].get(urls[1]).status_code == 200

    def test_only_a_picture(self, make_user, as_user, api):
        client = as_user(make_user("a@exemple.cd"))
        assert self.put(client, samples.pdf()).status_code == 400
        assert self.put(client, b"rien").status_code == 400
        assert self.put(api).status_code == 401

    def test_shown_on_the_songs(self, leader, as_user, api):
        client = as_user(leader("d@exemple.cd"))
        r = client.post(
            f"{API}contributions/",
            {"kind": "LYRICS", "title": "Chant", "text": "La la"},
            headers={"Idempotency-Key": str(uuid.uuid4())},
        )
        assert r.status_code == 201
        since = api.get(f"{API}works/changes/?since=0").data["seq"]
        url = self.put(client).data["photo"]
        [work] = api.get(f"{API}works/changes/?since={since}").data["works"]
        assert work["versions"][0]["resources"][0]["contributor"]["photo"] == url
