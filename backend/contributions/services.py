"""Publication, doublons et modération. Toute écriture sur une ressource passe par ici."""

from datetime import timedelta

from django.db import IntegrityError, transaction
from django.db.models import Exists, OuterRef
from django.utils import timezone
from rest_framework.exceptions import APIException, PermissionDenied, ValidationError

from audit.models import record
from common.text import normalize, similarity
from library.models import Kind, Resource, ResourceFile, Status, Work, WorkVersion
from media import pictures
from media import services as media

from .models import Contribution, Decision, DuplicateCandidate, Removal, Report

SIMILAR_TITLE = 0.8
SAME_CONTENT = "Contenu identique"
UNDO_DELAY = timedelta(days=30)
LIVE = (Status.PROCESSING, Status.PUBLISHED, Status.TO_REVIEW)

# Changements de statut qu'un administrateur peut faire à la main.
TRANSITIONS = {
    Status.PUBLISHED: {Status.TO_REVIEW, Status.HIDDEN, Status.ARCHIVED},
    Status.TO_REVIEW: {Status.PUBLISHED, Status.HIDDEN},
    Status.HIDDEN: {Status.PUBLISHED, Status.ARCHIVED},
    Status.ARCHIVED: {Status.PUBLISHED},
    Status.PROCESSING: set(),
}


class Conflict(APIException):
    status_code = 409

    def __init__(self, code, detail, **extra):
        super().__init__(detail, code)
        self.detail = {"code": code, "detail": detail, **extra}


def similar_works(title):
    """Œuvres au titre proche, meilleures d'abord. Compare aussi les autres titres.

    Le calcul se fait ici, sans extension de base : suffisant pour des milliers de chants.
    """
    wanted = normalize(title)
    if not wanted:
        return []
    scores = {}
    # Une œuvre vidée par un rattachement ne doit plus être proposée.
    titles = Work.objects.filter(
        Exists(Resource.objects.filter(version__work=OuterRef("pk"), status__in=LIVE))
    )
    rows = [
        *titles.values_list("pk", "title_normalized"),
        *((pk, normalize(t)) for pk, t in titles.values_list("pk", "aliases__title") if t),
    ]
    for pk, other in rows:
        score = 1.0 if other == wanted else similarity(wanted, other)
        if score >= SIMILAR_TITLE:
            scores[pk] = max(score, scores.get(pk, 0))
    works = Work.objects.in_bulk(scores)
    best = sorted(scores.items(), key=lambda item: -item[1])[:5]
    return [(works[pk], round(score, 2)) for pk, score in best]


def _check_files(kind, uploads):
    if kind == Kind.LYRICS:
        if uploads:
            raise ValidationError({"files": "Des paroles s'envoient en texte, sans fichier."})
        return []
    if not uploads:
        raise ValidationError({"files": "Ajoute un fichier."})
    inspected = []
    for upload in uploads:
        try:
            inspected.append((upload, media.fingerprint(upload), media.inspect(upload)))
        except ValidationError as error:
            raise ValidationError({"files": [f"{upload.name} : {error.detail[0]}"]}) from error
    families = [inspection.family for _, _, inspection in inspected]
    if kind == Kind.AUDIO and families != ["audio"]:
        raise ValidationError({"files": "Un audio est un seul fichier MP3, M4A ou WAV."})
    if kind == Kind.SCORE and "audio" in families:
        raise ValidationError({"files": "Une partition est faite de PDF ou d'images JPG ou PNG."})
    _check_length(sum(inspection.page_count or 0 for _, _, inspection in inspected))
    return inspected


def _check_length(pages):
    if pages > media.MAX_PAGES:
        raise ValidationError({"files": f"Une partition a {media.MAX_PAGES} pages au plus."})


def _identical(kind, text, hashes):
    """Ressources encore en vie qui ont exactement le même contenu."""
    queryset = Resource.objects.filter(kind=kind, status__in=LIVE).select_related("version__work")
    if kind == Kind.LYRICS:
        return list(queryset.filter(text_normalized=normalize(text)))
    found = queryset.filter(files__media__sha256=hashes[0], files__page_no=1)
    return [
        resource
        for resource in found.prefetch_related("files__media")
        if [file.media.sha256 for file in resource.files.all()] == hashes
    ]


def _refuse_same_place(identical, version, voice):
    for other in identical:
        if other.version_id == version.pk and other.voice_id == (voice.pk if voice else None):
            raise Conflict(
                "already_published",
                "Ce contenu existe déjà pour cette version et cette voix.",
                resource=str(other.pk),
                work=str(other.version.work_id),
            )


def _refuse_second_lyrics(version, exclude=None):
    """Une version a un seul texte publié, sinon le choriste ne saurait lequel chanter."""
    lyrics = version.resources.published().filter(kind=Kind.LYRICS).exclude(pk=exclude)
    if other := lyrics.first():
        raise Conflict(
            "lyrics_exist",
            "Cette version a déjà des paroles publiées. Modifie-les, ou crée une autre version.",
            resource=str(other.pk),
            work=str(version.work_id),
        )


def _ask_about(matches):
    """« Ce contenu existe déjà ? » : seule une personne peut répondre."""
    if matches:
        raise Conflict(
            "similar_found",
            "Un contenu proche existe déjà. Choisis de le compléter ou confirme ton choix.",
            matches=[
                {
                    "work": str(w.pk),
                    "title": w.title,
                    "resource": str(r.pk) if r else None,
                    "score": score,
                    "reasons": reasons,
                }
                for w, r, score, reasons in matches
            ],
        )


def _lock(resource_id):
    """Verrouille le chant, puis la ressource : toujours dans cet ordre, sans blocage croisé."""
    Work.objects.select_for_update(of=("self",)).get(versions__resources=resource_id)
    return Resource.objects.select_for_update(of=("self",)).get(pk=resource_id)


def in_trash(work):
    return Removal.objects.filter(work=work, resource=None, restored_at=None).exists()


def _refuse_trashed(work):
    if in_trash(work):
        raise Conflict("in_trash", "Ce chant est dans la corbeille.", work=str(work.pk))


def publish(author, idempotency_key, **data):
    """Publie une ressource. Renvoie (contribution, créée ?).

    `similar_choice` répond à « ce chant existe déjà ? » :
    vide = poser la question (409), DISTINCT = c'est autre chose, UNSURE = un administrateur
    tranchera.
    """
    if not author.can_publish:
        raise PermissionDenied("Seul un dirigeant peut publier.")
    sent = Contribution.objects.select_related("resource")
    if known := sent.filter(author=author, idempotency_key=idempotency_key).first():
        return known, False
    inspected = _check_files(data["kind"], data.get("files") or [])
    try:
        with transaction.atomic():
            return _publish(author, idempotency_key, inspected, **data), True
    except IntegrityError:
        # Le même envoi est arrivé deux fois en même temps.
        if known := sent.filter(author=author, idempotency_key=idempotency_key).first():
            return known, False
        raise


def _publish(
    author,
    idempotency_key,
    inspected,
    *,
    kind,
    work=None,
    new_work=None,
    version=None,
    new_version=None,
    voice=None,
    text="",
    language="",
    similar_choice="",
    distinct_from=(),
    rights=False,
    files=None,
    **details,
):
    if work:
        Work.objects.select_for_update().get(pk=work.pk)
        _refuse_trashed(work)
    hashes = [sha256 for _, sha256, _ in inspected]
    identical = _identical(kind, text, hashes)
    similar = []
    if new_work:
        similar = similar_works(new_work["title"])
        work = Work.objects.create(**new_work)
        version = WorkVersion.objects.create(work=work, is_original=True, **(new_version or {}))
    elif new_version:
        # Déjà créée par un envoi dont la réponse s'est perdue : on y range la suite.
        version = work.versions.filter(label__iexact=new_version["label"]).first()
        version = version or WorkVersion.objects.create(work=work, **new_version)
    elif version is None:
        version = work.versions.filter(is_original=True).first() or work.versions.first()
        version = version or WorkVersion.objects.create(work=work, is_original=True)
    _refuse_same_place(identical, version, voice)

    matches = [(r.version.work, r, 1.0, [SAME_CONTENT]) for r in identical]
    seen = {match[0].pk for match in matches}
    matches += [(w, None, s, ["Titre proche"]) for w, s in similar if w.pk not in seen]
    awaited = _awaited(work, seen)
    if similar_choice not in ("DISTINCT", "UNSURE"):
        _ask_about([m for m in matches if m[1] or m[0].pk not in distinct_from])
    unsure = bool(awaited) or bool(matches) and similar_choice == "UNSURE"
    matches += awaited
    if kind == Kind.LYRICS and not unsure:
        _refuse_second_lyrics(version)
    community = author.community
    resource = Resource.objects.create(
        version=version,
        kind=kind,
        voice=voice,
        text=text,
        language=language,
        status=Status.TO_REVIEW if unsure else Status.PUBLISHED,
        published_at=None if unsure else timezone.now(),
        contributor=author,
        community=community,
        district=community.district if community else None,
        ministry=author.ministry,
        **details,
    )
    _store_files(resource, inspected)
    if kind == Kind.SCORE and not unsure:
        _default_cover(work)
    for matched_work, matched_resource, score, reasons in matches:
        DuplicateCandidate.objects.create(
            resource=resource,
            matched_work=matched_work,
            matched_resource=matched_resource,
            score=score,
            reasons=reasons,
            decision=Decision.PENDING if unsure else Decision.DISTINCT,
            decided_by=None if unsure else author,
            decided_at=None if unsure else timezone.now(),
        )
    return Contribution.objects.create(
        author=author,
        idempotency_key=idempotency_key,
        resource=resource,
        checks={"sha256": hashes, "matches": len(matches), "rights": rights},
    )


def _awaited(work, seen):
    """Un chant qui attend une décision : ses nouveaux contenus attendent avec lui."""
    if work.versions.filter(resources__status=Status.PUBLISHED).exists():
        return []
    pending = DuplicateCandidate.objects.filter(
        resource__version__work=work,
        resource__status=Status.TO_REVIEW,
        decision=Decision.PENDING,
    ).exclude(matched_work__in=seen)
    found = {c.matched_work_id: c for c in pending.select_related("matched_work")}
    return [(c.matched_work, None, c.score, ["Même envoi"]) for c in found.values()]


def _store_files(resource, inspected, start=1):
    for number, (upload, sha256, inspection) in enumerate(inspected, start=start):
        ResourceFile.objects.create(
            resource=resource, page_no=number, media=media.store(upload, sha256, inspection)
        )


def _default_cover(work):
    """Sans image choisie, un chant montre la première page de sa partition."""
    work = Work.objects.select_for_update().get(pk=work.pk)
    if work.cover_chosen:
        return
    page = (
        ResourceFile.objects.filter(
            resource__version__work=work,
            resource__kind=Kind.SCORE,
            resource__status=Status.PUBLISHED,
            page_no=1,
        )
        .select_related("media")
        .order_by("-resource__version__is_original", "resource__scope", "resource__created_at")
        .first()
    )
    cover = pictures.from_score(page.media) if page else None
    if cover != work.cover:
        work.cover = cover
        work.save(update_fields=["cover"])


@transaction.atomic
def set_cover(work_id, actor, upload):
    """Choisit l'image d'un chant, ou revient à celle par défaut si `upload` est vide.

    Permis à l'administrateur et aux dirigeants qui ont publié dans ce chant.
    """
    work = Work.objects.select_for_update().get(pk=work_id)
    author = actor.can_publish and Resource.objects.filter(
        version__work=work, contributor=actor, status__in=LIVE
    )
    if not (actor.is_administrator or (author and author.exists())):
        raise PermissionDenied("Tu peux changer l'image des chants que tu as publiés.")
    before = work.cover.sha256 if work.cover else None
    if upload is None:
        work.cover_chosen = False
        work.save(update_fields=["cover_chosen"])
        _default_cover(work)
        work.refresh_from_db()
    else:
        if media.inspect(upload).family != "image":
            raise ValidationError({"file": "Choisis une image JPG ou PNG."})
        work.cover, work.cover_chosen = pictures.from_upload(upload), True
        work.save(update_fields=["cover", "cover_chosen"])
    after = work.cover.sha256 if work.cover else None
    record(actor, "cover", work, {"sha256": before}, {"sha256": after})
    return work


def _set_status(resource, status):
    if status == Status.PUBLISHED:
        _refuse_trashed(resource.version.work)
    if status == Status.PUBLISHED and resource.kind == Kind.LYRICS:
        _refuse_second_lyrics(resource.version, exclude=resource.pk)
    resource.status = status
    if status == Status.PUBLISHED and resource.published_at is None:
        resource.published_at = timezone.now()
    resource.save(update_fields=["status", "published_at"])
    if resource.kind == Kind.SCORE:
        _default_cover(resource.version.work)


EDITABLE = (
    "label", "performers", "text", "language", "translation", "translation_language", "voice",
    "cues",
)  # fmt: skip


def _lock_for_change(resource_id, actor):
    """Le dirigeant change ses publications, l'administrateur toutes."""
    resource = _lock(resource_id)
    owner = actor.can_publish and resource.contributor_id == actor.pk
    if not (owner or actor.is_administrator):
        raise PermissionDenied("Tu peux modifier seulement tes publications.")
    if resource.status == Status.ARCHIVED:
        raise ValidationError("Ce contenu a été supprimé.")
    return resource


def may_change_work(work, actor):
    """Le chant entier : l'administrateur, ou le dirigeant qui a tout publié dedans."""
    if actor.is_administrator:
        return True
    if not actor.can_publish:
        return False
    owners = Resource.objects.filter(version__work=work).exclude(status=Status.ARCHIVED)
    return set(owners.order_by().values_list("contributor", flat=True)) == {actor.pk}


def _lock_work_for_change(work_id, actor):
    work = Work.objects.select_for_update(of=("self",)).get(pk=work_id)
    if not may_change_work(work, actor):
        raise PermissionDenied("Tu peux modifier seulement les chants que tu as publiés.")
    return work


WORK_FIELDS = ("title", "author", "composer", "description", "category")


def _plain(changes):
    """Pour le journal, en JSON : une voix par son code, une catégorie par son nom."""
    return {
        name: value
        if value is None or isinstance(value, str)
        else getattr(value, "code", str(value))
        for name, value in changes.items()
    }


@transaction.atomic
def edit_work(work_id, actor, **changes):
    """Corrige le titre, l'auteur, le compositeur, la description ou la catégorie."""
    work = _lock_work_for_change(work_id, actor)
    _refuse_trashed(work)
    changes = {k: v for k, v in changes.items() if k in WORK_FIELDS and v != getattr(work, k)}
    if changes:
        before = {name: getattr(work, name) for name in changes}
        for name, value in changes.items():
            setattr(work, name, value)
        work.save(update_fields=list(changes))
        record(actor, "edit_work", work, _plain(before), _plain(changes))
    return work


@transaction.atomic
def replace_files(resource_id, actor, uploads, similar_choice=""):
    """Met un bon fichier à la place d'un mauvais. L'ancien reste sur le serveur."""
    resource = _lock_for_change(resource_id, actor)
    if resource.kind == Kind.LYRICS:
        raise ValidationError({"files": "Des paroles s'envoient en texte, sans fichier."})
    inspected = _check_files(resource.kind, uploads)
    hashes = [sha256 for _, sha256, _ in inspected]
    before = [file.media.sha256 for file in resource.files.select_related("media")]
    if hashes == before:
        return resource
    identical = [r for r in _identical(resource.kind, "", hashes) if r.pk != resource.pk]
    _refuse_same_place(identical, resource.version, resource.voice)
    if similar_choice != "DISTINCT":
        _ask_about([(r.version.work, r, 1.0, [SAME_CONTENT]) for r in identical])
    resource.files.all().delete()
    _store_files(resource, inspected)
    # Rien ne dit que le nouvel audio suit les mêmes temps que l’ancien ou les autres voix.
    resource.sync_group_id, resource.cues = None, {}
    resource.save(update_fields=["sync_group_id", "cues"])
    if resource.kind == Kind.SCORE:
        _default_cover(resource.version.work)
    record(actor, "replace_files", resource, {"sha256": before}, {"sha256": hashes})
    return resource


def _archive(resources):
    statuses = {str(resource.pk): resource.status for resource in resources}
    for resource in resources:
        resource.status = Status.ARCHIVED
        resource.save(update_fields=["status"])
    return statuses


@transaction.atomic
def remove_resource(resource_id, actor):
    """Met un audio, une partition ou des paroles à la corbeille."""
    resource = _lock_for_change(resource_id, actor)
    work = resource.version.work
    removal = Removal.objects.create(
        work=work, resource=resource, statuses=_archive([resource]), removed_by=actor
    )
    if resource.kind == Kind.SCORE:
        _default_cover(work)
    record(actor, "remove", resource, removal.statuses, {"removal": str(removal.pk)})
    return removal


@transaction.atomic
def remove_work(work_id, actor):
    """Met un chant entier à la corbeille. L'envoyer deux fois ne change rien."""
    work = Work.objects.select_for_update(of=("self",)).get(pk=work_id)
    known = Removal.objects.filter(work=work, resource=None, restored_at=None).first()
    if known and (actor.is_administrator or known.removed_by_id == actor.pk):
        return known
    if not may_change_work(work, actor):
        raise PermissionDenied("Tu peux supprimer seulement les chants que tu as publiés.")
    left = Resource.objects.select_for_update(of=("self",)).filter(version__work=work)
    statuses = _archive(list(left.exclude(status=Status.ARCHIVED).order_by("pk")))
    if not statuses:
        raise ValidationError("Ce chant n'a plus de contenu.")
    removal = Removal.objects.create(work=work, statuses=statuses, removed_by=actor)
    record(actor, "remove", work, statuses, {"removal": str(removal.pk)})
    return removal


@transaction.atomic
def restore(removal_id, actor):
    """Remet chaque contenu dans son état d'avant : un contenu masqué reste masqué."""
    work_id = Removal.objects.values_list("work", flat=True).get(pk=removal_id)
    work = Work.objects.select_for_update(of=("self",)).get(pk=work_id)
    removal = Removal.objects.select_for_update(of=("self",)).get(pk=removal_id)
    if removal.restored_at:
        return removal
    if removal.resource_id:
        _refuse_trashed(work)
    removal.restored_by, removal.restored_at = actor, timezone.now()
    removal.save()
    resources = Resource.objects.select_for_update(of=("self",)).filter(
        pk__in=removal.statuses, status=Status.ARCHIVED
    )
    for resource in resources.order_by("pk"):
        hashes = [file.media.sha256 for file in resource.files.select_related("media")]
        identical = _identical(resource.kind, resource.text, hashes)
        _refuse_same_place(identical, resource.version, resource.voice)
        _set_status(resource, removal.statuses[str(resource.pk)])
    record(actor, "restore", removal.resource or work, {}, removal.statuses)
    return removal


@transaction.atomic
def add_sheets(resource_id, actor, uploads):
    """Ajoute des feuilles à la fin d'une partition.

    Une feuille déjà présente est ignorée : renvoyer après une coupure ne la double pas.
    """
    resource = _lock_for_change(resource_id, actor)
    if resource.kind != Kind.SCORE:
        raise ValidationError({"files": "Seule une partition peut recevoir d'autres feuilles."})
    inspected = _check_files(Kind.SCORE, uploads)
    files = list(resource.files.select_related("media"))
    known = {file.media.sha256 for file in files}
    fresh = []
    for item in inspected:
        if item[1] not in known:
            known.add(item[1])
            fresh.append(item)
    if fresh:
        pages = sum(file.media.page_count or 0 for file in files)
        _check_length(pages + sum(inspection.page_count or 0 for _, _, inspection in fresh))
        last = max((file.page_no for file in files), default=0)
        _store_files(resource, fresh, start=last + 1)
        record(actor, "add_sheets", resource, {"files": last}, {"files": last + len(fresh)})
    return resource


@transaction.atomic
def edit(resource_id, actor, **changes):
    """Corrige une publication : le dirigeant les siennes, l'administrateur toutes."""
    resource = _lock_for_change(resource_id, actor)
    if "text" in changes and (resource.kind == Kind.LYRICS) != bool(changes["text"].strip()):
        raise ValidationError({"text": "Le texte est réservé aux paroles, et ne peut être vide."})
    translated = changes.get("translation") or changes.get("translation_language")
    if translated and resource.kind != Kind.LYRICS:
        raise ValidationError({"translation": "La traduction est réservée aux paroles."})
    if changes.get("cues") and resource.kind != Kind.AUDIO:
        raise ValidationError({"cues": "Les paroles se calent sur un audio."})
    if changes.get("voice") and resource.kind == Kind.LYRICS:
        raise ValidationError({"voice": "Les paroles n'ont pas de voix."})
    changes = {k: v for k, v in changes.items() if k in EDITABLE and v != getattr(resource, k)}
    if "voice" in changes:
        hashes = [file.media.sha256 for file in resource.files.select_related("media")]
        others = [r for r in _identical(resource.kind, "", hashes) if r.pk != resource.pk]
        _refuse_same_place(others, resource.version, changes["voice"])
    if changes:
        before = {name: getattr(resource, name) for name in changes}
        for name, value in changes.items():
            setattr(resource, name, value)
        resource.save(update_fields=list(changes))
        if "voice" in changes and resource.kind == Kind.SCORE:
            _default_cover(resource.version.work)
        record(actor, "edit", resource, _plain(before), _plain(changes))
    return resource


@transaction.atomic
def change_status(resource_id, status, reason, actor):
    resource = _lock(resource_id)
    trashed = Removal.objects.filter(restored_at=None, statuses__has_key=str(resource.pk))
    if trashed.exists():
        raise ValidationError({"status": "Restaure ce contenu depuis la corbeille."})
    if status not in TRANSITIONS[resource.status]:
        old, new = resource.get_status_display(), Status(status).label
        raise ValidationError({"status": f"Passage impossible de « {old} » à « {new} »."})
    pending = resource.duplicates.filter(decision=Decision.PENDING)
    if status == Status.PUBLISHED and pending.exists():
        raise ValidationError({"status": "Tranche d'abord les doublons possibles."})
    before = resource.status
    _set_status(resource, status)
    record(actor, "status", resource, {"status": before}, {"status": status, "reason": reason})
    return resource


@transaction.atomic
def decide(candidate_id, decision, actor, version=None, label=""):
    """Tranche un doublon. Rien n'est effacé : la ressource change seulement de place."""
    candidate = DuplicateCandidate.objects.select_for_update().get(pk=candidate_id)
    if candidate.decision != Decision.PENDING:
        raise ValidationError("Ce doublon est déjà tranché.")
    resource = _lock(candidate.resource_id)
    if resource.status == Status.ARCHIVED:
        raise ValidationError("Ce contenu a été supprimé.")
    work = candidate.matched_work
    before = {"version": str(resource.version_id), "status": resource.status}
    if decision != Decision.DISTINCT:
        _refuse_trashed(work)
        if decision == Decision.NEW_VERSION:
            if work.versions.filter(label__iexact=label).exists():
                raise ValidationError({"label": "Cette version existe déjà pour ce chant."})
            version = WorkVersion.objects.create(work=work, label=label)
        elif version is None:
            version = work.versions.first()
        elif version.work_id != work.pk:
            raise ValidationError({"version": "Cette version appartient à un autre chant."})
        hashes = [file.media.sha256 for file in resource.files.select_related("media")]
        others = _identical(resource.kind, resource.text, hashes)
        _refuse_same_place([r for r in others if r.pk != resource.pk], version, resource.voice)
        candidate.previous_version = resource.version
        resource.version = version
        resource.save(update_fields=["version"])
    candidate.decision = decision
    candidate.decided_by, candidate.decided_at = actor, timezone.now()
    candidate.save()
    if decision != Decision.DISTINCT:
        # La ressource a trouvé sa place : les autres rapprochements n'ont plus d'objet.
        resource.duplicates.filter(decision=Decision.PENDING).update(
            decision=Decision.DISTINCT, decided_by=actor, decided_at=timezone.now()
        )
    still_pending = resource.duplicates.filter(decision=Decision.PENDING).exists()
    if resource.status == Status.TO_REVIEW and not still_pending:
        _set_status(resource, Status.PUBLISHED)
    elif resource.kind == Kind.SCORE:
        _default_cover(resource.version.work)
    after = {"version": str(resource.version_id), "status": resource.status, "decision": decision}
    record(actor, "duplicate", resource, before, after)
    return candidate


@transaction.atomic
def undo(candidate_id, actor):
    candidate = DuplicateCandidate.objects.select_for_update().get(pk=candidate_id)
    if candidate.decision == Decision.PENDING:
        raise ValidationError("Ce doublon n'est pas encore tranché.")
    if candidate.decided_at < timezone.now() - UNDO_DELAY:
        raise ValidationError("Cette décision a plus de 30 jours.")
    resource = _lock(candidate.resource_id)
    if resource.status == Status.ARCHIVED:
        raise ValidationError("Ce contenu a été supprimé.")
    before = {"version": str(resource.version_id), "decision": candidate.decision}
    if candidate.previous_version_id:
        resource.version = candidate.previous_version
    if resource.status == Status.PUBLISHED:
        resource.status = Status.TO_REVIEW
    left = Work.objects.get(versions=before["version"])
    resource.save(update_fields=["version", "status"])
    if resource.kind == Kind.SCORE:
        _default_cover(left)
        _default_cover(resource.version.work)
    candidate.decision, candidate.previous_version = Decision.PENDING, None
    candidate.decided_by = candidate.decided_at = None
    candidate.save()
    record(actor, "duplicate_undo", resource, before, {"version": str(resource.version_id)})
    return candidate


def report(resource, reporter, reason):
    with transaction.atomic():
        existing = Report.objects.filter(
            resource=resource, reporter=reporter, resolved_at__isnull=True
        ).first()
        return existing or Report.objects.create(
            resource=resource, reporter=reporter, reason=reason
        )


@transaction.atomic
def resolve_report(report_id, actor):
    item = Report.objects.select_for_update().get(pk=report_id)
    if item.resolved_at is None:
        item.resolved_by, item.resolved_at = actor, timezone.now()
        item.save()
        record(actor, "report_resolved", item.resource, {}, {"report": str(item.pk)})
    return item
