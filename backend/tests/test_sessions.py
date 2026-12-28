import jwt
import pytest
from conftest import PASSWORD, last_code
from django.conf import settings as django_settings
from django.core import mail
from django.utils import timezone

from accounts.models import User

pytestmark = pytest.mark.django_db
LOGIN = "/api/v1/auth/login/"
REFRESH = "/api/v1/auth/refresh/"
RESET = "/api/v1/auth/password/reset/"
CONFIRM = "/api/v1/auth/password/reset/confirm/"
NEW = "Nouvelle-harmonie-77"


def login(api, email="esther@exemple.cd", password=PASSWORD):
    return api.post(LOGIN, {"email": email, "password": password})


def test_login_refresh_logout(api, make_user):
    make_user("esther@exemple.cd")
    first = login(api, " Esther@exemple.cd").data
    second = api.post(REFRESH, {"refresh": first["refresh"]}).data
    assert api.post(REFRESH, {"refresh": first["refresh"]}).status_code == 401  # déjà utilisé
    assert api.post("/api/v1/auth/logout/", {"refresh": second["refresh"]}).status_code == 200
    assert api.post(REFRESH, {"refresh": second["refresh"]}).status_code == 401


def test_token_uses_asymmetric_key(api, make_user):
    make_user("esther@exemple.cd")
    token = login(api).data["access"]
    assert jwt.get_unverified_header(token)["alg"] == "ES256"
    public = django_settings.SIMPLE_JWT["VERIFYING_KEY"]
    assert "PUBLIC" in public and jwt.decode(token, public, algorithms=["ES256"])


def test_wrong_password_and_unknown_email_look_the_same(api, make_user):
    make_user("esther@exemple.cd")
    wrong, unknown = login(api, password="faux"), login(api, "inconnu@exemple.cd")
    assert wrong.status_code == unknown.status_code == 401
    assert wrong.data == unknown.data


def test_lock_after_five_failures(api, make_user):
    user = make_user("esther@exemple.cd")
    for _ in range(5):
        login(api, password="faux")
    assert login(api).status_code == 401
    User.objects.filter(pk=user.pk).update(locked_until=timezone.now())
    assert login(api).status_code == 200


def test_failures_reset_after_success(api, make_user):
    make_user("esther@exemple.cd")
    for _ in range(2):
        for _ in range(4):
            login(api, password="faux")
        assert login(api).status_code == 200


def test_django_admin_has_the_same_lock(client, make_user):
    make_user("admin@exemple.cd", role="ADMIN")
    form = {"username": "admin@exemple.cd", "password": "faux"}
    for _ in range(5):
        client.post("/admin/login/", form)
    client.post("/admin/login/", {**form, "password": PASSWORD})
    assert client.get("/admin/").status_code == 302


def test_unverified_login_leads_back_to_the_code(api, make_user):
    make_user("esther@exemple.cd", email_verified_at=None)
    r = login(api)
    assert r.status_code == 403 and r.data["code"] == "email_not_verified"
    again = login(api)  # pas de second e-mail dans la minute
    assert again.data["challenge_id"] == r.data["challenge_id"] and len(mail.outbox) == 1
    body = {"challenge_id": r.data["challenge_id"], "code": last_code()}
    assert api.post("/api/v1/auth/verify-email/", body).status_code == 200


def test_blocked_account(api, make_user):
    user = make_user("esther@exemple.cd")
    tokens = login(api).data
    User.objects.filter(pk=user.pk).update(is_active=False)
    assert login(api).status_code == 401
    assert api.post(REFRESH, {"refresh": tokens["refresh"]}).status_code == 401
    api.credentials(HTTP_AUTHORIZATION=f"Bearer {tokens['access']}")
    assert api.get("/api/v1/me/").status_code == 401


def test_password_reset_closes_sessions(api, make_user):
    make_user("esther@exemple.cd")
    old = login(api).data
    challenge = api.post(RESET, {"email": "esther@exemple.cd"}).data["challenge_id"]
    body = {"challenge_id": challenge, "code": last_code(), "password": "court"}
    assert api.post(CONFIRM, body).status_code == 400  # n'use pas le code
    assert api.post(CONFIRM, {**body, "password": NEW}).status_code == 204
    assert api.post(REFRESH, {"refresh": old["refresh"]}).status_code == 401
    assert login(api).status_code == 401
    assert login(api, password=NEW).status_code == 200
    api.credentials(HTTP_AUTHORIZATION=f"Bearer {old['access']}")
    assert api.get("/api/v1/me/").status_code == 401


def test_reset_for_unknown_email_sends_nothing(api, make_user):
    make_user("esther@exemple.cd")
    known = api.post(RESET, {"email": "esther@exemple.cd"})
    unknown = api.post(RESET, {"email": "inconnu@exemple.cd"})
    assert known.status_code == unknown.status_code == 202
    assert set(known.data) == set(unknown.data) and len(mail.outbox) == 1


def test_reset_code_cannot_verify_email(api, make_user):
    make_user("esther@exemple.cd")
    challenge = api.post(RESET, {"email": "esther@exemple.cd"}).data["challenge_id"]
    body = {"challenge_id": challenge, "code": last_code()}
    assert api.post("/api/v1/auth/verify-email/", body).status_code == 400


def test_change_password(api, make_user):
    make_user("esther@exemple.cd")
    old = login(api).data
    api.credentials(HTTP_AUTHORIZATION=f"Bearer {old['access']}")
    url = "/api/v1/me/password/"
    assert api.post(url, {"current_password": "faux", "password": NEW}).status_code == 400
    fresh = api.post(url, {"current_password": PASSWORD, "password": NEW}).data
    assert api.get("/api/v1/me/").status_code == 401
    api.credentials(HTTP_AUTHORIZATION=f"Bearer {fresh['access']}")
    assert api.get("/api/v1/me/").status_code == 200
    assert api.post(REFRESH, {"refresh": old["refresh"]}).status_code == 401


def test_ip_rate_limit(api, make_user):
    make_user("esther@exemple.cd")
    codes = [login(api, f"x{i}@exemple.cd").status_code for i in range(61)]
    assert codes[59] == 401 and codes[60] == 429
