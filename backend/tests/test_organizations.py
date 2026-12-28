import os

import pytest
from django.core.management import CommandError, call_command

from common.models import uuid7
from organizations.models import Community, Flock, Ministry

pytestmark = pytest.mark.django_db
API = "/api/v1/"


def test_public_lists_follow_the_hierarchy(api, church):
    ngafula, lemba = church["ngafula"], church["lemba"]
    assert [f["name"] for f in api.get(f"{API}fields/").data] == ["Kinshasa"]
    assert len(api.get(f"{API}districts/?field={church['field'].id}").data) == 2
    assert len(api.get(f"{API}communities/?district={ngafula.id}").data) == 1
    assert api.get(f"{API}communities/?district={lemba.id}").data == []
    assert api.get(f"{API}communities/?district=abc").status_code == 400


def test_ministries_are_loaded_in_order(api):
    labels = [m["label"] for m in api.get(f"{API}ministries/").data]
    assert len(labels) == 11 and labels[0] == "Diacre" and labels[-1] == "Apôtre patriarche"


@pytest.mark.parametrize("path", ["fields", "districts", "flocks", "communities", "ministries"])
@pytest.mark.parametrize("role", [None, "CHORISTE", "DIRIGEANT"])
def test_writes_are_admin_only(api, make_user, as_user, path, role):
    client = as_user(make_user("a@exemple.cd", role=role)) if role else api
    expected = 403 if role else 401
    assert client.post(f"{API}{path}/", {"name": "X", "label": "X"}).status_code == expected
    item = client.get(f"{API}{path}/").data[0]
    assert client.patch(f"{API}{path}/{item['id']}/", {"name": "X"}).status_code == expected


class TestAdmin:
    @pytest.fixture
    def client(self, make_user, as_user):
        return as_user(make_user("admin@exemple.cd", role="ADMIN"))

    def test_create_and_unique_name(self, client, church):
        body = {"name": "Kimwenza", "district": str(church["ngafula"].id)}
        assert client.post(f"{API}communities/", body).status_code == 201
        again = client.post(f"{API}communities/", {**body, "name": "KIMWENZA"})
        assert again.status_code == 400
        assert "existe déjà" in str(again.data["__all__"])  # affiché tel quel par l'application
        other = {**body, "district": str(church["lemba"].id)}
        assert client.post(f"{API}communities/", other).status_code == 201

    def test_flock_must_match_district(self, client, church):
        body = {"name": "X", "district": str(church["lemba"].id), "flock": str(church["flock"].id)}
        r = client.post(f"{API}communities/", body)
        assert r.status_code == 400 and "flock" in r.data

    def test_district_with_communities_only_or_with_both(self, client, church):
        lemba, flock = str(church["lemba"].id), str(church["flock"].id)
        url = f"{API}communities/"
        # Un district peut porter le même nom que sa communauté, et se passer de bergerie.
        r = client.post(url, {"name": "Lemba", "district": lemba})
        assert r.status_code == 201 and r.data["flock"] is None
        # La bergerie suffit : son district suit.
        r = client.post(url, {"name": "Kimwenza", "flock": flock}, format="json")
        assert r.status_code == 201 and r.data["district"] == church["ngafula"].id
        direct = {"name": "Directe", "district": str(church["ngafula"].id)}
        assert client.post(url, direct).status_code == 201
        assert "district" in client.post(url, {"name": "Perdue"}).data

    def test_moving_a_flock_takes_its_communities(self, client, church):
        lemba, community = church["lemba"], church["community"]
        url = f"{API}flocks/{church['flock'].id}/"
        twin = Community.objects.create(name="CITÉ VERTE", district=lemba)
        refused = client.patch(url, {"district": str(lemba.id)})
        assert refused.status_code == 400 and "Cité Verte" in str(refused.data["district"])
        twin.name = "Autre"
        twin.save()
        assert client.patch(url, {"district": str(lemba.id)}).status_code == 200
        community.refresh_from_db()
        assert (community.district, community.flock) == (lemba, church["flock"])
        assert community.row_version == 2  # les téléphones verront le changement

    def test_moving_a_community_leaves_its_flock(self, client, church):
        url = f"{API}communities/{church['community'].id}/"
        assert client.patch(url, {"district": str(church["ngafula"].id)}).data["flock"]
        r = client.patch(url, {"district": str(church["lemba"].id)})
        assert r.status_code == 200 and r.data["flock"] is None
        r = client.patch(url, {"flock": str(church["flock"].id)})
        assert r.status_code == 200 and r.data["district"] == church["ngafula"].id

    def test_archive_hides_but_keeps(self, client, api, church):
        url = f"{API}communities/{church['community'].id}/"
        assert client.patch(url, {"is_archived": True}).status_code == 200
        assert api.get(f"{API}communities/").data == []
        assert api.get(f"{API}communities/?archived=true").data == []
        assert len(client.get(f"{API}communities/?archived=true").data) == 1
        assert client.delete(url).status_code == 405

    def test_row_version_increases(self, client, church):
        url = f"{API}communities/{church['community'].id}/"
        client.patch(url, {"name": "Cité Verte II"})
        community = Community.objects.get(pk=church["community"].pk)
        assert (community.row_version, community.name) == (2, "Cité Verte II")
        assert community.created_at


def test_django_admin_offers_one_consistent_place(client, make_user, church):
    client.force_login(make_user("admin@exemple.cd", role="ADMIN"))
    url = "/admin/organizations/community/"
    page = client.get(f"{url}add/").content.decode()
    assert "Lemba (sans bergerie)" in page and "Mont Ngafula › Nord" in page
    body = {"name": "Kimwenza", "place": str(church["flock"].id)}
    assert client.post(f"{url}add/", body).status_code == 302
    community = Community.objects.get(name="Kimwenza")
    assert (community.district, community.flock) == (church["ngafula"], church["flock"])
    again = client.post(f"{url}add/", {**body, "name": "KIMWENZA"})
    assert again.status_code == 200 and "existe déjà" in again.content.decode()
    move = {"name": "Kimwenza", "place": str(church["lemba"].id)}
    assert client.post(f"{url}{community.pk}/change/", move).status_code == 302
    community.refresh_from_db()
    assert (community.district, community.flock) == (church["lemba"], None)
    flock_url = f"/admin/organizations/flock/{church['flock'].id}/change/"
    move = {"name": "Nord", "district": str(church["lemba"].id)}
    assert client.post(flock_url, move).status_code == 302
    church["community"].refresh_from_db()
    assert church["community"].district == church["lemba"]


def test_uuid7_is_valid_and_sorted():
    ids = [uuid7() for _ in range(3)]
    assert all(i.version == 7 and i.variant.startswith("specified in RFC") for i in ids)
    assert ids[0].int >> 80 <= ids[-1].int >> 80


def test_seed_demo_is_repeatable_and_dev_only(settings):
    with pytest.raises(CommandError):
        call_command("seed_demo")
    settings.DEBUG = True
    call_command("seed_demo")
    call_command("seed_demo")
    assert Community.objects.count() == 4 and Flock.objects.count() == 1
    assert Ministry.objects.count() == 11


def test_openapi_schema_has_no_warning():
    call_command("spectacular", "--validate", "--fail-on-warn", "--file", os.devnull)
