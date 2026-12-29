import json

import pytest
from django.core.management import CommandError, call_command

API = "/api/v1/"


@pytest.fixture
def build(tmp_path):
    def make(code, content=b"PK apk", application="cd.enaa.authentic_sounds", variant="release"):
        folder = tmp_path / f"build{code}"
        folder.mkdir(exist_ok=True)
        (folder / "app-release.apk").write_bytes(content)
        element = {
            "versionCode": code,
            "versionName": f"0.{code}.0",
            "outputFile": "app-release.apk",
        }
        (folder / "output-metadata.json").write_text(
            json.dumps(
                {"applicationId": application, "variantName": variant, "elements": [element]}
            )
        )
        return str(folder)

    return make


def test_phone_finds_and_resumes_the_latest_version(api, build, tmp_path):
    assert api.get(f"{API}app/latest/").status_code == 404
    assert api.get(f"{API}app/file/").status_code == 404
    call_command("publish_app", build(2, b"ancienne"))
    call_command("publish_app", build(3, b"nouvelle version"), notes="Playlists")
    found = api.get(f"{API}app/latest/").data
    assert (found["version"], found["build"], found["notes"]) == ("0.3.0", 3, "Playlists")
    assert found["size"] == 16
    whole = api.get(found["url"])
    assert b"".join(whole.streaming_content) == b"nouvelle version"
    assert found["sha256"] in whole["ETag"]
    rest = api.get(found["url"], HTTP_RANGE="bytes=9-", HTTP_IF_RANGE=whole["ETag"])
    assert rest.status_code == 206
    assert b"".join(rest.streaming_content) == b"version"
    assert len(list((tmp_path / "app").glob("*.apk"))) == 1


def test_refuses_old_or_foreign_versions(api, build, tmp_path):
    call_command("publish_app", build(3))
    for folder in [
        build(3),
        build(2),
        build(4, application="com.autre"),
        build(5, variant="debug"),
        str(tmp_path / "vide"),
    ]:
        with pytest.raises(CommandError):
            call_command("publish_app", folder)
    assert api.get(f"{API}app/latest/").data["build"] == 3
