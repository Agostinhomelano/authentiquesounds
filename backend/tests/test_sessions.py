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
    assert api.post("/api/v1/auth/logout/", {"refresh": second["refresh"]}).status_code == 200
    assert api.post(REFRESH, {"refresh": second["refresh"]}).status_code == 401


def renew(api, tokens):
    return api.post(REFRESH, {"refresh": tokens["refresh"]})


def test_a_lost_answer_does_not_close_the_session(api, make_user):
    make_user("esther@exemple.cd")
    first = login(api).data
    lost = renew(api, first).data
    received = renew(api, first).data  # la première réponse n'est jamais arrivée
    last = renew(api, received).data
    # Le nouveau a servi : l'ancien et celui qui s'est perdu ne valent plus rien.
    for old in (first, lost):
        refused = renew(api, old)
        assert refused.status_code == 401 and refused.data["code"] == "token_not_valid"
    assert renew(api, last).status_code == 200


def test_renewing_leaves_other_devices_alone(api, make_user):
    make_user("esther@exemple.cd")
    phone, tablet = login(api).data, login(api).data
    for _ in range(3):
        phone = renew(api, phone).data
    assert renew(api, tablet).status_code == 200


def on(api, device):
    return api.post(LOGIN, {"email": "esther@exemple.cd", "password": PASSWORD, "device": device})


def test_one_phone_at_a_time_and_the_web_beside_it(api, make_user):
    make_user("esther@exemple.cd")
    web, first = on(api, "web").data, on(api, "phone").data
    first = renew(api, first).data
    second = on(api, "phone").data
    refused = renew(api, first)
    assert refused.status_code == 401 and refused.data["code"] == "session_closed"
    assert "autre téléphone" in refused.data["detail"]
    assert renew(api, web).status_code == 200
    second = renew(api, second).data
    # Le premier téléphone revient : c'est l'autre qui se ferme.
    assert renew(api, on(api, "phone").data).status_code == 200
    assert renew(api, second).data["code"] == "session_closed"
    assert on(api, "montre").status_code == 400


def test_an_old_key_of_the_same_phone_is_not_another_phone(api, make_user):
    make_user("esther@exemple.cd")
    first = on(api, "phone").data
    second = renew(api, first).data
    renew(api, second)
    assert renew(api, first).data["code"] == "token_not_valid"


def test_a_session_from_before_says_its_device_when_renewing(api, make_user):
    make_user("esther@exemple.cd")
    web, old_phone = login(api).data, login(api).data
    web = api.post(REFRESH, {"refresh": web["refresh"], "device": "web"}).data
    on(api, "phone")
    assert renew(api, web).status_code == 200
    assert renew(api, old_phone).status_code == 401


def test_a_new_password_keeps_the_kind_of_device(api, make_user):
    make_user("esther@exemple.cd")
    web = on(api, "web").data
    api.credentials(HTTP_AUTHORIZATION=f"Bearer {web['access']}")
    fresh = api.post("/api/v1/me/password/", {"current_password": PASSWORD, "password": NEW}).data
    api.credentials()
    api.post(LOGIN, {"email": "esther@exemple.cd", "password": NEW, "device": "phone"})
    assert renew(api, fresh).status_code == 200


def test_logout_closes_lost_tokens_too(api, make_user):
    make_user("esther@exemple.cd")
    first = login(api).data
    lost, received = renew(api, first).data, renew(api, first).data
    assert api.post("/api/v1/auth/logout/", {"refresh": received["refresh"]}).status_code == 200
    for old in (first, lost, received):
        assert renew(api, old).status_code == 401


def test_a_closed_session_says_so(api, make_user):
    user = make_user("esther@exemple.cd")
    tokens = login(api).data
    user.set_password(NEW)
    user.save()
    assert renew(api, tokens).data["code"] == "session_closed"
    tokens = login(api, password=NEW).data
    User.objects.filter(pk=user.pk).update(is_active=False)
    assert renew(api, tokens).data["code"] == "session_closed"
    assert renew(api, {"refresh": "faux"}).data["code"] == "token_not_valid"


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
