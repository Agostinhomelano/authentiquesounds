import pytest

from accounts.models import RoleChange, User

pytestmark = pytest.mark.django_db
ME = "/api/v1/me/"


def role_url(user):
    return f"/api/v1/users/{user.pk}/role/"


def test_member_cannot_change_role_or_email_through_profile(make_user, as_user):
    user = make_user("a@exemple.cd")
    r = as_user(user).patch(ME, {"role": "ADMIN", "email": "x@exemple.cd", "nom": "Mbuyi"})
    user.refresh_from_db()
    assert r.status_code == 200
    assert (user.role, user.email, user.nom) == ("CHORISTE", "a@exemple.cd", "Mbuyi")


def test_switching_to_female_clears_ministry(make_user, as_user, signup):
    user = make_user("a@exemple.cd", sex="M", ministry_id=signup.ministry)
    client = as_user(user)
    assert client.patch(ME, {"nom": "Ilunga"}).data["ministry"]["label"] == "Diacre"
    assert client.patch(ME, {"sex": "F"}).data["ministry"] is None
    assert client.patch(ME, {"ministry": signup.ministry}).status_code == 400


def test_member_chooses_own_voice(make_user, as_user):
    user = make_user("a@exemple.cd")
    client = as_user(user)
    assert client.get(ME).data["voice"] == ""
    assert client.patch(ME, {"voice": "T"}).data["voice"] == "T"
    assert client.patch(ME, {"voice": "FULL"}).status_code == 400


@pytest.mark.parametrize("role", ["CHORISTE", "DIRIGEANT"])
def test_only_admin_manages_members(make_user, as_user, api, role):
    actor, target = make_user("a@exemple.cd", role=role), make_user("b@exemple.cd")
    for client, expected in [(as_user(actor), 403), (api, 401)]:
        body = {"role": "DIRIGEANT", "reason": "essai"}
        assert client.post(role_url(target), body).status_code == expected
        assert client.post(role_url(actor), body).status_code == expected
        assert client.get("/api/v1/users/").status_code == expected
        assert client.get(f"/api/v1/users/{target.pk}/").status_code == expected
    assert not RoleChange.objects.exists()


def test_admin_assigns_role_with_history(make_user, as_user):
    admin, target = make_user("admin@exemple.cd", role="ADMIN"), make_user("b@exemple.cd")
    client = as_user(admin)
    assert client.post(role_url(target), {"role": "DIRIGEANT"}).status_code == 400
    r = client.post(role_url(target), {"role": "DIRIGEANT", "reason": "Dirige la chorale"})
    assert r.status_code == 200 and r.data["role"] == "DIRIGEANT"
    change = RoleChange.objects.get()
    assert (change.old_role, change.new_role, change.changed_by) == ("CHORISTE", "DIRIGEANT", admin)
    same = client.post(role_url(target), {"role": "DIRIGEANT", "reason": "encore"})
    assert same.status_code == 400


def test_unverified_member_cannot_be_promoted(make_user, as_user):
    admin = make_user("admin@exemple.cd", role="ADMIN")
    target = make_user("b@exemple.cd", email_verified_at=None)
    r = as_user(admin).post(role_url(target), {"role": "ADMIN", "reason": "essai"})
    assert r.status_code == 400


def test_last_admin_is_protected(make_user, as_user):
    admin = make_user("admin@exemple.cd", role="ADMIN")
    client, body = as_user(admin), {"role": "CHORISTE", "reason": "départ"}
    assert client.post(role_url(admin), body).status_code == 400
    make_user("second@exemple.cd", role="ADMIN")
    assert client.post(role_url(admin), body).status_code == 200


def test_search_and_filters(make_user, as_user, django_assert_max_num_queries):
    client = as_user(make_user("admin@exemple.cd", role="ADMIN", nom="Zola", prenom="Paul"))
    for i in range(30):
        make_user(f"m{i}@exemple.cd", nom=f"Membre{i:02}")
    with django_assert_max_num_queries(3):
        page = client.get("/api/v1/users/").data
    assert page["count"] == 31 and len(page["results"]) == 25
    assert client.get("/api/v1/users/?search=zola+verte").data["count"] == 1
    assert client.get("/api/v1/users/?role=ADMIN").data["count"] == 1
    assert client.get("/api/v1/users/?community=abc").status_code == 400


class TestDjangoAdmin:
    def form(self, user, **extra):
        data = dict(nom=user.nom, prenom=user.prenom, sex=user.sex, community=user.community_id)
        return {**data, "new_role": user.role, "is_active": "on", **extra}

    def test_role_needs_reason_and_is_logged(self, client, make_user):
        admin, target = make_user("admin@exemple.cd", role="ADMIN"), make_user("b@exemple.cd")
        client.force_login(admin)
        url = f"/admin/accounts/user/{target.pk}/change/"
        assert client.get(url).status_code == 200
        client.post(url, self.form(target, new_role="DIRIGEANT"))
        target.refresh_from_db()
        assert target.role == "CHORISTE"
        client.post(url, self.form(target, new_role="DIRIGEANT", role_reason="Dirige"))
        target.refresh_from_db()
        assert target.role == "DIRIGEANT" and RoleChange.objects.count() == 1

    def test_last_admin_cannot_be_blocked_or_demoted(self, client, make_user):
        admin = make_user("admin@exemple.cd", role="ADMIN")
        client.force_login(admin)
        url = f"/admin/accounts/user/{admin.pk}/change/"
        blocked = self.form(admin, nom="Autre")
        del blocked["is_active"]
        r = client.post(url, blocked, follow=True)
        assert "au moins un administrateur" in r.content.decode()
        demoted = self.form(admin, nom="Autre", new_role="CHORISTE", role_reason="x")
        client.post(url, demoted)
        admin.refresh_from_db()
        assert (admin.is_active, admin.role, admin.nom) == (True, "ADMIN", "Kabongo")

    @pytest.mark.parametrize("role", ["CHORISTE", "DIRIGEANT"])
    def test_closed_to_other_roles(self, client, make_user, role):
        client.force_login(make_user("a@exemple.cd", role=role))
        assert client.get("/admin/accounts/user/").status_code == 302

    def test_no_add_no_delete(self, client, make_user):
        admin = make_user("admin@exemple.cd", role="ADMIN")
        client.force_login(admin)
        assert client.get("/admin/accounts/user/add/").status_code == 403
        assert client.post(f"/admin/accounts/user/{admin.pk}/delete/").status_code == 403
        assert User.objects.count() == 1


def test_profile_gives_the_ids_needed_to_edit_it(make_user, as_user, church):
    place = as_user(make_user("a@exemple.cd")).get(ME).data["community"]
    assert place["id"] == str(church["community"].id)
    assert place["flock_id"] == str(church["flock"].id)
    assert place["district_id"] == str(church["ngafula"].id)
    assert place["field_id"] == str(church["field"].id)


def test_profile_works_without_community(make_user, as_user):
    client = as_user(make_user("a@exemple.cd", community=None))
    assert client.get(ME).data["community"] is None
    assert client.patch(ME, {"phone": "0810 555 014"}).data["phone"] == "+243810555014"
