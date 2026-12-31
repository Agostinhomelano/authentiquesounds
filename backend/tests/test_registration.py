import pytest
from conftest import PASSWORD, age_codes, last_code
from django.core import mail
from django.db import IntegrityError, transaction

from accounts.models import EmailCode, Role, User

pytestmark = pytest.mark.django_db
REGISTER = "/api/v1/auth/register/"
VERIFY = "/api/v1/auth/verify-email/"
RESEND = "/api/v1/auth/resend-code/"


def test_full_signup(api, signup):
    r = api.post(REGISTER, signup())
    assert r.status_code == 202
    user = User.objects.get()
    assert (user.role, user.email_verified_at, user.phone) == ("CHORISTE", None, "+243820555027")
    assert mail.outbox[0].to == ["esther@exemple.cd"]
    r = api.post(VERIFY, {"challenge_id": r.data["challenge_id"], "code": last_code()})
    assert r.status_code == 200
    api.credentials(HTTP_AUTHORIZATION=f"Bearer {r.data['access']}")
    me = api.get("/api/v1/me/").data
    assert me["email_verified"] and me["community"]["district"] == "Mont Ngafula"


def test_signup_keeps_the_voice(api, signup):
    assert api.post(REGISTER, signup(voice="Z")).status_code == 400
    assert api.post(REGISTER, signup(voice="S")).status_code == 202
    assert User.objects.get().voice == "S"


def test_code_is_not_stored_in_clear(api, signup):
    api.post(REGISTER, signup())
    assert last_code() not in str(EmailCode.objects.values().get())


@pytest.mark.parametrize("role", ["ADMIN", "DIRIGEANT"])
def test_role_in_request_is_ignored(api, signup, role):
    assert api.post(REGISTER, signup(role=role, is_active=True)).status_code == 202
    assert User.objects.get().role == Role.CHORISTE


def test_woman_cannot_have_ministry(api, signup):
    r = api.post(REGISTER, signup(sex="F", ministry=signup.ministry))
    assert r.status_code == 400 and "ministry" in r.data


def test_man_with_and_without_ministry(api, signup):
    r = api.post(REGISTER, signup(sex="M", ministry=signup.ministry))
    assert r.status_code == 202
    r = api.post(REGISTER, signup(sex="M", email="jean@exemple.cd"))
    assert r.status_code == 202
    assert User.objects.get(email="jean@exemple.cd").ministry is None


def test_database_refuses_ministry_for_woman(make_user, signup):
    user = make_user("a@exemple.cd")
    with pytest.raises(IntegrityError), transaction.atomic():
        User.objects.filter(pk=user.pk).update(ministry=signup.ministry)


@pytest.mark.parametrize(
    "bad",
    [
        {"password": "court"},
        {"password": "12345678901"},
        {"password": "esther@exemple.cd"},
        {"phone": "abc"},
        {"sex": "X"},
        {"community": "0199a000-0000-7000-8000-000000000000"},
        {"email": "pas-un-email"},
    ],
)
def test_invalid_signup(api, signup, bad):
    r = api.post(REGISTER, signup(**bad))
    assert r.status_code == 400 and set(r.data) == set(bad)
    assert not User.objects.exists() and not mail.outbox


def test_archived_community_refused(api, signup, church):
    church["community"].is_archived = True
    church["community"].save()
    assert api.post(REGISTER, signup()).status_code == 400


def test_existing_account_is_not_revealed_nor_changed(api, signup, make_user):
    user = make_user("esther@exemple.cd")
    before = user.password
    known = api.post(REGISTER, signup(email="Esther@Exemple.cd"))
    unknown = api.post(REGISTER, signup(email="autre@exemple.cd"))
    assert known.status_code == unknown.status_code == 202
    assert set(known.data) == set(unknown.data)
    assert known.data["detail"] == unknown.data["detail"]
    user.refresh_from_db()
    assert user.password == before
    assert "déjà un compte" in mail.outbox[0].subject
    # Même renvoyé, ce faux défi n'envoie aucun code.
    age_codes(seconds=61)
    count = len(mail.outbox)
    assert api.post(RESEND, {"challenge_id": known.data["challenge_id"]}).status_code == 202
    assert len(mail.outbox) == count


def test_third_party_cannot_hijack_pending_signup(api, signup):
    """Un tiers réinscrit la même adresse : le code reçu ne valide pas l'ancienne demande."""
    mine = api.post(REGISTER, signup()).data["challenge_id"]
    age_codes(seconds=61)
    assert api.post(REGISTER, signup(password="Mot-du-pirate-99")).status_code == 202
    r = api.post(VERIFY, {"challenge_id": mine, "code": last_code()})
    assert r.status_code == 400
    assert User.objects.get().email_verified_at is None


def test_code_locked_after_five_errors(api, signup):
    challenge = api.post(REGISTER, signup()).data["challenge_id"]
    good = last_code()
    wrong = "000000" if good != "000000" else "111111"
    for _ in range(5):
        assert api.post(VERIFY, {"challenge_id": challenge, "code": wrong}).status_code == 400
    assert api.post(VERIFY, {"challenge_id": challenge, "code": good}).status_code == 400


def test_code_expires_and_is_single_use(api, signup):
    body = {"challenge_id": api.post(REGISTER, signup()).data["challenge_id"], "code": last_code()}
    assert api.post(VERIFY, body).status_code == 200
    assert api.post(VERIFY, body).status_code == 400
    body["challenge_id"] = api.post(REGISTER, signup(email="b@exemple.cd")).data["challenge_id"]
    body["code"] = last_code()
    age_codes(minutes=11)
    assert api.post(VERIFY, body).status_code == 400


def test_resend_cooldown_and_replacement(api, signup):
    first = api.post(REGISTER, signup()).data
    old_code = last_code()
    assert 55 <= first["retry_after"] <= 60
    r = api.post(RESEND, {"challenge_id": first["challenge_id"]})
    assert r.status_code == 429 and int(r["Retry-After"]) <= 60
    age_codes(seconds=61)
    second = api.post(RESEND, {"challenge_id": first["challenge_id"]}).data
    assert len(mail.outbox) == 2
    old = {"challenge_id": first["challenge_id"], "code": old_code}
    assert api.post(VERIFY, old).status_code == 400
    new = {"challenge_id": second["challenge_id"], "code": last_code()}
    assert api.post(VERIFY, new).status_code == 200


def test_five_emails_per_hour(api, signup):
    for _ in range(5):
        assert api.post(REGISTER, signup()).status_code == 202
        age_codes(seconds=61)
    assert api.post(REGISTER, signup()).status_code == 429
    assert len(mail.outbox) == 5


def test_email_failure_is_reported(api, signup, settings):
    settings.EMAIL_BACKEND = "backend.inexistant.EmailBackend"
    r = api.post(REGISTER, signup())
    assert r.status_code == 503 and r.data["detail"].code == "email_unavailable"


def test_password_is_never_returned(api, signup):
    assert PASSWORD not in str(api.post(REGISTER, signup()).data)
