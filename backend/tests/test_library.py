import time
import uuid

import pytest
import samples
from django.db import IntegrityError, transaction

from accounts.models import Role
from audit.models import AuditLog
from contributions.models import Contribution, DuplicateCandidate, Report
from library.models import Category, Resource, Status, VoicePart, Work
from media.models import MediaFile

pytestmark = pytest.mark.django_db
API = "/api/v1/"


@pytest.fixture
def leader(make_user):
    return make_user("dirigeant@exemple.cd", role="DIRIGEANT")


@pytest.fixture
def admin(make_user, as_user):
    return as_user(make_user("admin@exemple.cd", role="ADMIN"))


@pytest.fixture
def send(leader, as_user):
    def send(*contents, user=leader, key=None, **data):
        if contents:
            data["files"] = [samples.upload(c, f"f{i}") for i, c in enumerate(contents)]
        return as_user(user).post(
            f"{API}contributions/",
            data,
            format="multipart",
            headers={"Idempotency-Key": str(key or uuid.uuid4())},
        )

    return send


@pytest.fixture
def song(send):
    r = send(samples.wav(), kind="AUDIO", title="Grâce infinie", voice="A", author="Mbuyi")
    assert r.status_code == 201, r.data
    return r.data


def lyrics(send, **data):
    return send(kind="LYRICS", **{"text": "Ta grâce me porte\nEt je chante", **data})


class TestPublish:
    def test_new_song_is_online_at_once(self, song, api, church):
        assert song["resource"]["status"] == "PUBLISHED"
        work = api.get(f"{API}works/{song['work']}/").data
        [version] = work["versions"]
        assert version["is_original"] and work["audio"] == ["A"] and not work["has_lyrics"]
        [resource] = version["resources"]
        assert resource["scope"] == "PART" and resource["files"][0]["duration_ms"] == 1000
        assert resource["contributor"] == {
            "name": "Esther Kabongo",
            "photo": None,
            "ministry": None,
            "community": "Cité Verte",
            "district": "Mont Ngafula",
        }
        assert "exemple.cd" not in str(work)

    def test_lyrics_alone(self, send, api):
        r = lyrics(send, title="Ma prière", language="Français")
        assert r.status_code == 201
        assert r.data["resource"]["files"] == [] and r.data["resource"]["scope"] == "FULL"
        [work] = api.get(f"{API}works/?kind=LYRICS").data["results"]
        assert work["has_lyrics"] and work["audio"] == [] and work["score"] == []

    def test_lyrics_with_translation(self, send, leader, as_user, song, api):
        latin = {"language": "Latin", "translation": "Jour de colère"}
        r = lyrics(send, title="Requiem", **latin, translation_language="Français")
        assert r.status_code == 201, r.data
        assert r.data["resource"]["translation"] == "Jour de colère"
        url = f"{API}resources/{r.data['resource']['id']}/"
        mine = as_user(leader)
        assert mine.patch(url, {"translation": "Ce jour-là"}).status_code == 200
        [version] = api.get(f"{API}works/{r.data['work']}/").data["versions"]
        assert version["resources"][0]["translation"] == "Ce jour-là"
        assert version["resources"][0]["translation_language"] == "Français"
        audio = f"{API}resources/{song['resource']['id']}/"
        assert mine.patch(audio, {"translation": "X"}).status_code == 400
        r = send(samples.wav(level=9), kind="AUDIO", work=song["work"], voice="T", translation="X")
        assert r.status_code == 400

    def test_one_published_lyrics_per_version(self, send, song):
        assert lyrics(send, work=song["work"]).status_code == 201
        r = lyrics(send, work=song["work"], text="Un autre texte")
        assert r.status_code == 409 and r.data["code"] == "lyrics_exist"
        r = lyrics(send, work=song["work"], text="Un autre texte", version_label="Lingala")
        assert r.status_code == 201

    def test_photo_pages_keep_their_order(self, send, song):
        pages = [samples.image(color=c) for c in ("red", "blue", "green")]
        r = send(*pages, kind="SCORE", work=song["work"])
        files = r.data["resource"]["files"]
        assert r.status_code == 201 and [f["page_no"] for f in files] == [1, 2, 3]
        assert files[1]["sha256"] == MediaFile.objects.order_by("created_at")[2].sha256

    def test_score_on_several_sheets_grows_later(
        self, send, song, leader, as_user, make_user, api, admin
    ):
        """La même partition continue sur une autre feuille, PDF ou photo."""
        r = send(samples.pdf(2), samples.image(), kind="SCORE", work=song["work"])
        assert r.status_code == 201, r.data
        score = r.data["resource"]["id"]
        seq = api.get(f"{API}works/changes/?since=0").data["seq"]

        def add(client, *contents, resource=score):
            files = [samples.upload(c, f"f{i}") for i, c in enumerate(contents)]
            url = f"{API}resources/{resource}/files/"
            return client.post(url, {"files": files}, format="multipart")

        mine = as_user(leader)
        r = add(mine, samples.pdf(3))
        assert r.status_code == 200, r.data
        assert [(f["page_no"], f["page_count"]) for f in r.data["files"]] == [
            (1, 2),
            (2, 1),
            (3, 3),
        ]
        # Le téléphone l'apprend, et la nouvelle feuille se lit.
        changed = api.get(f"{API}works/changes/?since={seq}").data["works"]
        assert [w["id"] for w in changed] == [song["work"]]
        assert mine.get(f"{API}resources/{score}/files/3/").status_code == 200
        # Renvoyée après une coupure : pas de double.
        assert len(add(mine, samples.pdf(3)).data["files"]) == 3
        assert AuditLog.objects.filter(action="add_sheets").count() == 1
        assert len(add(admin, samples.image(color="red")).data["files"]) == 4

        assert add(mine).status_code == 400
        assert add(mine, samples.wav()).status_code == 400
        assert add(mine, samples.pdf(95)).status_code == 400
        assert add(mine, samples.pdf(), resource=song["resource"]["id"]).status_code == 400
        assert add(api, samples.pdf()).status_code == 401
        assert add(as_user(make_user("c@exemple.cd")), samples.pdf()).status_code == 403
        other = make_user("autre@exemple.cd", role="DIRIGEANT")
        assert add(as_user(other), samples.pdf()).status_code == 403
        assert Resource.objects.get(pk=score).files.count() == 4

    @pytest.mark.parametrize("role, expected", [(None, 401), ("CHORISTE", 403)])
    def test_only_leaders(self, api, make_user, as_user, role, expected):
        client = as_user(make_user("x@exemple.cd", role=role)) if role else api
        body = {"kind": "LYRICS", "title": "X", "text": "Y"}
        r = client.post(
            f"{API}contributions/", body, headers={"Idempotency-Key": str(uuid.uuid4())}
        )
        assert r.status_code == expected and Work.objects.count() == 0

    def test_same_key_never_publishes_twice(self, send):
        key = uuid.uuid4()
        first = lyrics(send, title="Ma prière", key=key)
        again = lyrics(send, title="Ma prière", key=key)
        assert (first.status_code, again.status_code) == (201, 200)
        assert first.data["id"] == again.data["id"] and Resource.objects.count() == 1

    @pytest.mark.parametrize(
        "content, data",
        [
            (None, {"kind": "AUDIO", "title": "X"}),
            (samples.pdf(), {"kind": "AUDIO", "title": "X"}),
            (samples.wav(), {"kind": "SCORE", "title": "X"}),
            (samples.wav(), {"kind": "AUDIO", "title": "X", "text": "Y"}),
            (samples.wav(), {"kind": "AUDIO"}),
            (samples.wav(), {"kind": "AUDIO", "title": "X", "voice": "Z"}),
            (None, {"kind": "LYRICS", "title": "X"}),
            (None, {"kind": "LYRICS", "title": "X", "text": "   "}),
            (None, {"kind": "LYRICS", "title": "X", "text": "Y", "voice": "A"}),
            (samples.pdf(), {"kind": "LYRICS", "title": "X", "text": "Y"}),
        ],
    )
    def test_incoherent_requests_leave_nothing(self, send, content, data):
        r = send(*([content] if content else []), **data)
        assert r.status_code == 400, r.data
        assert Work.objects.count() == MediaFile.objects.count() == 0

    def test_missing_key_and_foreign_version(self, send, song, leader, as_user):
        body = {"kind": "LYRICS", "title": "X", "text": "Y"}
        assert as_user(leader).post(f"{API}contributions/", body).status_code == 400
        other = lyrics(send, title="Tout autre chant").data
        r = lyrics(send, work=song["work"], version=other["resource"]["version"], text="Z")
        assert r.status_code == 400 and "version" in r.data


class TestDuplicates:
    def test_identical_at_the_same_place_is_refused(self, send, song):
        for choice in ({}, {"similar_choice": "DISTINCT"}):
            r = send(samples.wav(), kind="AUDIO", work=song["work"], voice="A", **choice)
            assert r.status_code == 409 and r.data["code"] == "already_published"
            assert r.data["resource"] == song["resource"]["id"]

    def test_similar_title_asks_before_creating(self, send, song):
        data = dict(kind="SCORE", title="Grace infini")
        r = send(samples.pdf(), **data)
        assert r.status_code == 409 and r.data["code"] == "similar_found"
        assert r.data["matches"][0]["work"] == song["work"]
        assert Work.objects.count() == 1 and MediaFile.objects.count() == 1
        r = send(samples.pdf(), **data, similar_choice="DISTINCT")
        assert r.status_code == 201 and r.data["resource"]["status"] == "PUBLISHED"
        assert DuplicateCandidate.objects.get().decision == "DISTINCT"

    def test_a_title_already_set_aside_is_not_asked_again(self, send, song):
        data = dict(title="Grace infini", distinct_from=[song["work"]], rights="true")
        # Le fichier est celui d'un autre chant : la question reste utile.
        r = send(samples.wav(), kind="AUDIO", **data)
        assert r.status_code == 409 and r.data["matches"][0]["resource"]
        r = send(samples.wav(level=5), kind="AUDIO", **data)
        assert r.status_code == 201 and r.data["resource"]["status"] == "PUBLISHED"
        assert DuplicateCandidate.objects.get().decision == "DISTINCT"
        assert Contribution.objects.get(resource=r.data["resource"]["id"]).checks["rights"] is True

    def test_identical_elsewhere_is_stored_once(self, send, song):
        data = dict(kind="AUDIO", work=song["work"], voice="T")
        assert send(samples.wav(), **data).status_code == 409
        assert send(samples.wav(), **data, similar_choice="DISTINCT").status_code == 201
        assert MediaFile.objects.count() == 1 and Resource.objects.count() == 2

    def test_similar_search(self, leader, as_user, make_user, song):
        url = f"{API}contributions/similar/?title=GRACE infinie"
        [found] = as_user(leader).get(url).data
        assert found["work"] == song["work"] and found["score"] == 1
        assert as_user(make_user("c@exemple.cd")).get(url).status_code == 403

    @pytest.fixture
    def doubt(self, send, song):
        r = send(samples.pdf(), kind="SCORE", title="Grace infini", similar_choice="UNSURE")
        assert r.status_code == 201 and r.data["resource"]["status"] == "TO_REVIEW"
        return r.data

    def test_doubtful_stays_hidden_then_attached_then_undone(
        self, doubt, song, admin, api, leader, as_user
    ):
        file = f"{API}resources/{doubt['resource']['id']}/files/1/"
        assert api.get(f"{API}works/{doubt['work']}/").status_code == 404
        assert api.get(file).status_code == 404 and as_user(leader).get(file).status_code == 200

        [candidate] = admin.get(f"{API}duplicates/").data["results"]
        url = f"{API}duplicates/{candidate['id']}/"
        assert admin.post(f"{url}decide/", {"decision": "ATTACHED"}).status_code == 200
        work = api.get(f"{API}works/{song['work']}/").data
        assert work["score"] == ["FULL"] and work["version_count"] == 1
        assert api.get(f"{API}works/{doubt['work']}/").status_code == 404
        assert Work.objects.filter(pk=doubt["work"]).exists()  # rien n'est effacé
        assert admin.post(f"{url}decide/", {"decision": "DISTINCT"}).status_code == 400

        assert admin.post(f"{url}undo/").status_code == 200
        resource = Resource.objects.get(pk=doubt["resource"]["id"])
        assert str(resource.version.work_id) == doubt["work"]
        assert resource.status == Status.TO_REVIEW
        assert set(AuditLog.objects.values_list("action", flat=True)) == {
            "duplicate",
            "duplicate_undo",
        }

    def test_new_version_or_distinct(self, doubt, song, admin, api):
        [candidate] = admin.get(f"{API}duplicates/").data["results"]
        url = f"{API}duplicates/{candidate['id']}/"
        assert admin.post(f"{url}decide/", {"decision": "NEW_VERSION"}).status_code == 400
        body = {"decision": "NEW_VERSION", "label": "En sol"}
        assert admin.post(f"{url}decide/", body).status_code == 200
        assert api.get(f"{API}works/{song['work']}/").data["version_count"] == 2
        admin.post(f"{url}undo/")
        assert admin.post(f"{url}decide/", {"decision": "DISTINCT"}).status_code == 200
        assert api.get(f"{API}works/{doubt['work']}/").status_code == 200

    def test_administrator_can_listen_before_deciding(self, doubt, admin, api, monkeypatch):
        [row] = admin.get(f"{API}duplicates/").data["results"]
        url = row["resource"]["files"][0]["url"]
        assert row["work"] == doubt["work"] and row["matched_versions"][0]["label"]
        assert api.get(url).status_code == 200  # le lecteur n'envoie pas la session
        assert api.get(url[:-3]).status_code == 404
        other = Resource.objects.exclude(pk=doubt["resource"]["id"]).get()
        Resource.objects.filter(pk=other.pk).update(status=Status.HIDDEN)
        key = url.split("?")[1]
        assert api.get(f"{API}resources/{other.pk}/files/1/?{key}").status_code == 404
        later = time.time() + 3660
        monkeypatch.setattr("time.time", lambda: later)
        assert api.get(url).status_code == 404

    def test_next_contents_wait_with_the_song(self, doubt, send, song, admin, api):
        """Sinon le chant paraîtrait par son deuxième contenu, sans décision."""
        r = send(samples.wav(level=5), kind="AUDIO", work=doubt["work"])
        assert r.status_code == 201 and r.data["resource"]["status"] == "TO_REVIEW"
        assert api.get(f"{API}works/{doubt['work']}/").status_code == 404
        rows = admin.get(f"{API}duplicates/").data["results"]
        assert [str(row["matched_work"]) for row in rows] == [song["work"]] * 2
        for row in rows:
            r = admin.post(f"{API}duplicates/{row['id']}/decide/", {"decision": "DISTINCT"})
            assert r.status_code == 200
        r = send(samples.wav(level=6), kind="AUDIO", work=doubt["work"], voice="S")
        assert r.data["resource"]["status"] == "PUBLISHED"

    def test_undo_expires_after_30_days(self, doubt, admin):
        from datetime import timedelta

        candidate = DuplicateCandidate.objects.get()
        url = f"{API}duplicates/{candidate.pk}/"
        admin.post(f"{url}decide/", {"decision": "DISTINCT"})
        candidate.refresh_from_db()
        candidate.decided_at -= timedelta(days=31)
        candidate.save()
        assert admin.post(f"{url}undo/").status_code == 400

    def test_status_cannot_bypass_the_decision(self, doubt, admin):
        url = f"{API}resources/{doubt['resource']['id']}/status/"
        body = {"status": "PUBLISHED", "reason": "ok"}
        assert admin.post(url, body).status_code == 400


class TestReading:
    def test_search_and_filters(self, send, song, api, church):
        lyrics(send, work=song["work"])
        lyrics(send, title="Noël ensemble", text="Joie sur la terre")

        def titles(query):
            r = api.get(f"{API}works/?{query}")
            assert r.status_code == 200, r.data
            return [w["title"] for w in r.data["results"]]

        assert titles("search=GRACE") == ["Grâce infinie"]
        assert titles("search=mbuyi") == ["Grâce infinie"]
        assert titles("search=joie terre") == ["Noël ensemble"]
        assert titles("search=grace joie") == []
        assert titles("kind=AUDIO&kind=LYRICS&voice=A") == ["Grâce infinie"]
        assert titles("voice=S") == []
        assert titles(f"district={church['ngafula'].id}") == ["Grâce infinie", "Noël ensemble"]
        assert titles(f"district={church['lemba'].id}") == []
        assert titles("ordering=recent")[0] == "Noël ensemble"
        for bad in ("category=abc", "kind=VIDEO"):
            assert api.get(f"{API}works/?{bad}").status_code == 400

    def test_list_query_count_does_not_grow(self, send, api, django_assert_max_num_queries):
        for title in ("Aube", "Berger", "Colombe", "Demeure", "Etoile"):
            lyrics(send, title=title, text=title)
        with django_assert_max_num_queries(6):
            assert api.get(f"{API}works/").data["count"] == 5

    def test_stream_ranges(self, song, api):
        url, content = song["resource"]["files"][0]["url"], samples.wav()
        full = api.get(url)
        assert b"".join(full.streaming_content) == content
        assert full["Accept-Ranges"] == "bytes" and full["Content-Type"] == "audio/wav"
        size = len(content)
        for asked, start, end in [
            ("0-99", 0, 99),
            ("100-", 100, size - 1),
            ("-50", size - 50, size - 1),
            (f"0-{size * 2}", 0, size - 1),
        ]:
            r = api.get(url, headers={"Range": f"bytes={asked}"})
            assert r.status_code == 206
            assert r["Content-Range"] == f"bytes {start}-{end}/{size}"
            assert b"".join(r.streaming_content) == content[start : end + 1]
        assert api.get(url, headers={"Range": f"bytes={size}-"}).status_code == 416
        stale = {"Range": "bytes=0-9", "If-Range": '"ancien"'}
        assert api.get(url, headers=stale).status_code == 200

    def test_download_needs_an_account(self, song, api, make_user, as_user):
        url = song["resource"]["files"][0]["url"] + "download/"
        assert api.get(url).status_code == 401
        r = as_user(make_user("c@exemple.cd")).get(url)
        assert r.status_code == 200
        assert r["Content-Disposition"] == 'attachment; filename="grace-infinie-alto.wav"'
        r.close()

    def test_divided_voices(self, send, song, api, admin, leader, as_user):
        sent = send(samples.wav(level=5), kind="AUDIO", work=song["work"], voice="S1")
        assert sent.status_code == 201, sent.data
        send(samples.wav(level=6), kind="AUDIO", title="Autre chant", voice="S2")
        work = api.get(f"{API}works/{song['work']}/").data
        assert work["audio"] == ["S1", "A"]
        first = work["versions"][0]["resources"][0]
        shown = {k: v for k, v in first.items() if k.startswith("voice")}
        assert shown == {
            "voice": "S1",
            "voice_label": "Soprano 1",
            "voice_family": "S",
            "voice_position": 11,
        }

        def count(voice):
            return api.get(f"{API}works/?kind=AUDIO&voice={voice}").data["count"]

        # Soprano trouve ses divisions, l'inverse non.
        assert [count(v) for v in ("S", "S1", "S2", "A", "A1")] == [2, 1, 1, 1, 0]

    def test_administrator_adds_a_voice(self, api, admin, leader, as_user):
        url = f"{API}voices/"
        new = {"code": "S3", "label": "Soprano 3", "position": 13, "parent": "S"}
        assert as_user(leader).post(url, new).status_code == 403
        r = admin.post(url, new)
        assert r.status_code == 201, r.data
        assert admin.patch(f"{url}{r.data['id']}/", {"label": "Mezzo"}).status_code == 200
        for bad in (
            {"code": "S3"},
            {"code": "s 4"},
            {"code": "FULL"},
            {"label": "soprano 1"},
            {"parent": "S1"},
        ):
            data = {"code": "X", "label": "Autre", "position": 50, **bad}
            assert admin.post(url, data).status_code == 400, bad
        main = VoicePart.objects.get(code="S")
        assert admin.patch(f"{url}{main.pk}/", {"parent": "A"}).status_code == 400

    def test_voices_and_categories(self, api, admin):
        assert [v["code"] for v in api.get(f"{API}voices/").data] == [
            "S", "S1", "S2", "A", "A1", "A2", "T", "T1", "T2", "B", "B1", "B2",
        ]  # fmt: skip
        category = Category.objects.get(label="Noël")
        assert api.patch(f"{API}categories/{category.pk}/", {}).status_code == 401
        r = admin.patch(f"{API}categories/{category.pk}/", {"is_hidden": True})
        assert r.status_code == 200
        assert "Noël" not in [c["label"] for c in api.get(f"{API}categories/").data]
        assert admin.post(f"{API}categories/", {"label": "LOUANGES"}).status_code == 400


class TestModeration:
    def test_edit_own_only(self, send, make_user, as_user, leader, admin):
        r = lyrics(send, title="Ma prière")
        url = f"{API}resources/{r.data['resource']['id']}/"
        other = as_user(make_user("autre@exemple.cd", role="DIRIGEANT"))
        assert other.patch(url, {"text": "Pirate"}).status_code == 403
        assert as_user(leader).patch(url, {"text": " "}).status_code == 400
        assert as_user(leader).patch(url, {"text": "Corrigé"}).data["text"] == "Corrigé"
        assert admin.patch(url, {"language": "Lingala"}).data["language"] == "Lingala"
        ignored = as_user(leader).patch(url, {"status": "HIDDEN"})
        assert ignored.data["status"] == "PUBLISHED"
        leader.role = "CHORISTE"
        leader.save()
        assert as_user(leader).patch(url, {"text": "Encore"}).status_code == 403
        assert AuditLog.objects.filter(action="edit").count() == 2

    def test_text_is_only_for_lyrics(self, song, leader, as_user):
        url = f"{API}resources/{song['resource']['id']}/"
        assert as_user(leader).patch(url, {"text": "X"}).status_code == 400

    def test_hide_and_republish(self, song, admin, api, leader, as_user):
        url = f"{API}resources/{song['resource']['id']}/status/"
        body = {"status": "HIDDEN", "reason": "Mauvaise prise"}
        assert as_user(leader).post(url, body).status_code == 403
        assert admin.post(url, {"status": "HIDDEN"}).status_code == 400
        assert admin.post(url, body).status_code == 200
        assert api.get(f"{API}works/").data["count"] == 0
        assert api.get(song["resource"]["files"][0]["url"]).status_code == 404
        assert admin.post(url, {**body, "status": "PUBLISHED"}).status_code == 200
        assert admin.post(url, {**body, "status": "PROCESSING"}).status_code == 400
        assert AuditLog.objects.filter(action="status").count() == 2

    def test_republishing_lyrics_respects_the_rule(self, send, song, admin):
        first = lyrics(send, work=song["work"]).data["resource"]["id"]
        url = f"{API}resources/{first}/status/"
        admin.post(url, {"status": "HIDDEN", "reason": "Fautes"})
        assert lyrics(send, work=song["work"], text="Texte juste").status_code == 201
        r = admin.post(url, {"status": "PUBLISHED", "reason": "Retour"})
        assert r.status_code == 409 and r.data["code"] == "lyrics_exist"

    def test_reports(self, song, api, make_user, as_user, admin):
        url = f"{API}resources/{song['resource']['id']}/report/"
        member = as_user(make_user("c@exemple.cd"))
        assert api.post(url, {"reason": "Son coupé"}).status_code == 401
        for _ in range(2):
            assert member.post(url, {"reason": "Son coupé"}).status_code == 201
        assert member.get(f"{API}reports/").status_code == 403
        [item] = admin.get(f"{API}reports/").data["results"]
        assert (item["work"], item["kind"], item["voice_label"]) == (song["work"], "AUDIO", "Alto")
        assert admin.post(f"{API}reports/{item['id']}/resolve/").status_code == 200
        assert admin.get(f"{API}reports/").data["count"] == 0 and Report.objects.count() == 1

    def test_my_publications(self, song, leader, as_user, make_user):
        assert as_user(leader).get(f"{API}contributions/").data["count"] == 1
        other = as_user(make_user("autre@exemple.cd", role="DIRIGEANT"))
        assert other.get(f"{API}contributions/").data["count"] == 0
        assert Contribution.objects.count() == 1


def test_database_refuses_incoherent_rows(song, leader):
    version = Resource.objects.get().version
    base = dict(version=version, contributor=leader)
    for bad in (
        dict(kind="LYRICS"),
        dict(kind="AUDIO", text="X"),
        dict(kind="LYRICS", text="X", voice=VoicePart.objects.first()),
    ):
        with pytest.raises(IntegrityError), transaction.atomic():
            Resource.objects.create(**base, **bad)


def test_django_admin_pages(client, make_user, song):
    client.force_login(make_user("admin@exemple.cd", role="ADMIN"))
    for page in ("library/work", "library/resource", "library/category", "audit/auditlog"):
        assert client.get(f"/admin/{page}/", {"q": "Grâce"}, secure=True).status_code == 200
    assert client.get(f"/admin/library/work/{song['work']}/change/", secure=True).status_code == 200


def test_scores_are_for_leaders(send, song, api, as_user, make_user, leader, admin):
    """Visiteurs et choristes ont les audios et les paroles, jamais les partitions."""
    score = send(samples.pdf(), kind="SCORE", work=song["work"]).data["resource"]["id"]
    singer = as_user(make_user("choriste@exemple.cd"))
    other = as_user(make_user("autre@exemple.cd", role=Role.DIRIGEANT))
    for client in (api, singer, other, as_user(leader), admin):
        allowed = client not in (api, singer)
        page = f"{API}resources/{score}/files/1/"
        audio = f"{API}resources/{song['resource']['id']}/files/1/"
        assert client.get(page).status_code == (200 if allowed else 404)
        if client is not api:
            assert client.get(f"{page}download/").status_code == (200 if allowed else 404)
        assert client.get(audio).status_code == 200
    # Ancien dirigeant : même ses propres partitions se ferment.
    type(leader).objects.filter(pk=leader.pk).update(role=Role.CHORISTE)
    leader.refresh_from_db()
    assert as_user(leader).get(f"{API}resources/{score}/files/1/").status_code == 404


def test_several_complete_versions(send, api, admin):
    """Un chant a plusieurs enregistrements et plusieurs partitions complètes."""
    first = send(samples.wav(level=1), kind="AUDIO", title="Mokonzi", version_label="Concert")
    work = first.data["work"]
    key = str(uuid.uuid4())
    slow = dict(kind="AUDIO", work=work, version_label="Version lente")
    r = send(samples.wav(level=2), key=key, **slow)
    assert r.status_code == 201, r.data
    # La réponse s'est perdue : le même envoi revient, puis un autre contenu.
    again = send(samples.wav(level=2), key=key, **slow)
    assert again.status_code == 200 and again.data["id"] == r.data["id"]
    score = send(samples.pdf(), kind="SCORE", work=work, version_label="version lente")
    assert score.data["resource"]["version"] == r.data["resource"]["version"]
    send(samples.pdf(2), kind="SCORE", work=work, version=first.data["resource"]["version"])
    versions = api.get(f"{API}works/{work}/").data["versions"]
    assert [(v["label"], v["is_original"]) for v in versions] == [
        ("Concert", True),
        ("Version lente", False),
    ]
    for version in versions:
        assert [(r["kind"], r["scope"]) for r in version["resources"]] == [
            ("AUDIO", "FULL"),
            ("SCORE", "FULL"),
        ]
