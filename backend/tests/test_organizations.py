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
        assert client.post(f"{API}communities/", {**body, "name": "KIMWENZA"}).status_code == 400
        other = {**body, "district": str(church["lemba"].id)}
        assert client.post(f"{API}communities/", other).status_code == 201

    def test_flock_must_match_district(self, client, church):
        body = {"name": "X", "district": str(church["lemba"].id), "flock": str(church["flock"].id)}
        r = client.post(f"{API}communities/", body)
        assert r.status_code == 400 and "flock" in r.data
        moved = {"district": str(church["lemba"].id)}
        for path in (f"communities/{church['community'].id}/", f"flocks/{church['flock'].id}/"):
            assert client.patch(API + path, moved).status_code == 400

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
