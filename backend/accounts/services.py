"""Règles des comptes, partagées par l'API et l'administration Django."""

import logging
from uuid import uuid4

from django.db import IntegrityError, models, transaction
from django.utils import timezone
from rest_framework.exceptions import PermissionDenied, Throttled, ValidationError
from rest_framework_simplejwt.exceptions import (
    AuthenticationFailed,
    TokenBackendError,
    TokenError,
)
from rest_framework_simplejwt.token_blacklist.models import BlacklistedToken, OutstandingToken
from rest_framework_simplejwt.tokens import RefreshToken
from rest_framework_simplejwt.utils import get_md5_hash_password

from . import codes, leaders
from .codes import Purpose
from .models import ADMINS, EmailCode, LeaderRequest, Level, Role, RoleChange, User

logger = logging.getLogger("authentic_sounds.security")


def register(email, password, leader_request=False, **profile) -> EmailCode:
    """Crée un compte choriste non vérifié et envoie son code.

    Un compte jamais vérifié n'appartient encore à personne : une nouvelle inscription le
    remplace. Le code reste lié à cette inscription précise (challenge), donc un tiers ne peut
    pas faire valider son propre mot de passe par le vrai propriétaire de l'adresse.
    """
    email = email.strip().lower()
    try:
        with transaction.atomic():
            codes.check_rate(email)
            user = User.objects.select_for_update().filter(email=email).first()
            known = user is not None and user.email_verified_at is not None
            if known:
                User().set_password(password)  # même durée que pour une vraie inscription
            else:
                user = user or User(email=email)
                for name, value in profile.items():
                    setattr(user, name, value)
                user.role = Role.CHORISTE
                user.set_password(password)
                user.save()
                user.leader_requests.all().delete()
                if leader_request:  # visible une fois l'e-mail confirmé
                    LeaderRequest.objects.create(user=user)
            challenge, code = codes.issue(email, Purpose.VERIFY, None if known else user)
    except IntegrityError as error:  # deux inscriptions exactement en même temps
        raise Throttled(wait=60) from error
    if known:
        codes.send(email, *codes.ALREADY_REGISTERED)
    else:
        codes.send_code(challenge, code)
    return challenge


def request_code(email, purpose) -> EmailCode:
    """Envoie un code si un compte correspond. La réponse est la même sinon."""
    email = email.strip().lower()
    with transaction.atomic():
        codes.check_rate(email)
        user = User.objects.filter(email=email, is_active=True).first()
        challenge, code = codes.issue(email, purpose, user)
    codes.send_code(challenge, code)
    return challenge


def resend(challenge_id) -> EmailCode:
    """Renvoie un code pour la même demande, seulement si elle est la plus récente."""
    with transaction.atomic():
        old = EmailCode.objects.select_related("user").filter(id=challenge_id).first()
        if old is None:
            raise ValidationError("Cette demande n'existe plus. Recommence depuis le début.")
        newer = EmailCode.objects.filter(
            email=old.email, purpose=old.purpose, created_at__gt=old.created_at
        )
        if newer.exists():
            raise ValidationError("Une demande plus récente existe. Utilise le dernier code.")
        codes.check_rate(old.email)
        challenge, code = codes.issue(old.email, old.purpose, old.user)
    codes.send_code(challenge, code)
    return challenge


@transaction.atomic
def verify_email(challenge_id, code) -> User | None:
    user = codes.consume(challenge_id, code, Purpose.VERIFY)
    if user is None or not user.is_active:
        return None
    if user.email_verified_at is None:
        user.email_verified_at = timezone.now()
        user.save(update_fields=["email_verified_at"])
    return user


@transaction.atomic
def reset_password(challenge_id, code, password) -> User | None:
    user = codes.consume(challenge_id, code, Purpose.RESET)
    if user is None or not user.is_active:
        return None
    # Recevoir le code prouve aussi que l'adresse appartient à cette personne.
    user.email_verified_at = user.email_verified_at or timezone.now()
    user.failed_logins, user.locked_until = 0, None
    set_password(user, password)
    return user


@transaction.atomic
def set_password(user, password):
    """Change le mot de passe et ferme toutes les sessions."""
    user.set_password(password)
    user.save()
    close_sessions(user)


def close_sessions(user):
    active = OutstandingToken.objects.filter(user=user, blacklistedtoken__isnull=True)
    BlacklistedToken.objects.bulk_create(
        [BlacklistedToken(token=token) for token in active], ignore_conflicts=True
    )


class SessionClosed(AuthenticationFailed):
    """Mot de passe changé ou compte bloqué : l'appareil doit oublier ce compte."""

    default_detail = "Cette session a été fermée."
    default_code = "session_closed"


class Device(models.TextChoices):
    PHONE = "phone", "Téléphone"
    WEB = "web", "Navigateur"


def _open_phones(user):
    """Les jetons encore valables des téléphones. Une ancienne application ne dit rien."""
    for row, _ in _open_tokens(user):
        claims = RefreshToken(row.token, verify=False)
        if claims.get("device") != Device.WEB:
            yield row, claims.get("session")


def _open_tokens(user):
    """Les jetons de renouvellement encore valables, et celui dont chacun est né."""
    for row in OutstandingToken.objects.filter(
        user=user, blacklistedtoken__isnull=True, expires_at__gt=timezone.now()
    ):
        yield row, RefreshToken(row.token, verify=False).get("previous")


def _check_closed(token: str):
    """Un jeton refusé : dit si c'est parce que la session a été fermée exprès."""
    try:
        claims = RefreshToken(token, verify=False).get_token_backend().decode(token)
    except (TokenError, TokenBackendError):
        return  # faux ou périmé
    user = User.objects.filter(pk=claims.get("user_id"), is_active=True).first()
    if user is None or claims.get("hash_password") != get_md5_hash_password(user.password):
        raise SessionClosed
    session = claims.get("session")
    if (
        session
        and claims.get("device") == Device.PHONE
        and BlacklistedToken.objects.filter(token__jti=claims["jti"]).exists()
        and any(other and other != session for _, other in _open_phones(user))
    ):
        raise SessionClosed("Ton compte est maintenant ouvert sur un autre téléphone.")


@transaction.atomic
def renew(token: str, device: str = "") -> dict[str, str]:
    """Rend de nouveaux jetons.

    La réponse peut se perdre en route. Le jeton présenté reste donc valable jusqu'à ce que
    l'appareil se serve du suivant : c'est la preuve qu'il l'a bien reçu.
    """
    _check_closed(token)
    used = RefreshToken(token)
    # Deux renouvellements ensemble : le second attend, puis relit la liste noire.
    user = User.objects.select_for_update().get(pk=used["user_id"])
    used.check_blacklist()
    if previous := used.get("previous"):
        for row, parent in _open_tokens(user):
            if row.jti != used["jti"] and previous in (row.jti, parent):
                BlacklistedToken.objects.get_or_create(token=row)
    # Une session d'avant cette règle dit son appareil au premier renouvellement.
    return _issue(
        user,
        previous=used["jti"],
        session=used.get("session") or used["jti"],
        device=used.get("device") or device,
    )


@transaction.atomic
def log_out(token: str):
    """Ferme la session de cet appareil, avec les jetons perdus en route."""
    used = RefreshToken(token)
    user = User.objects.filter(pk=used["user_id"]).first()
    family = {used["jti"], used.get("previous")} - {None}
    for row, parent in _open_tokens(user):
        if row.jti in family or parent in family:
            BlacklistedToken.objects.get_or_create(token=row)


def _issue(user, **claims) -> dict[str, str]:
    refresh = RefreshToken.for_user(user)
    for name, value in claims.items():
        if value:
            refresh[name] = value
    OutstandingToken.objects.filter(jti=refresh["jti"]).update(token=str(refresh))
    return {"access": str(refresh.access_token), "refresh": str(refresh)}


@transaction.atomic
def tokens_for(user, device: str = "") -> dict[str, str]:
    """Ouvre une session. Un compte n'a qu'un téléphone à la fois : le dernier connecté.

    Le navigateur reste permis à côté.
    """
    if device == Device.PHONE:
        User.objects.select_for_update().get(pk=user.pk)
        for row, _ in list(_open_phones(user)):
            BlacklistedToken.objects.get_or_create(token=row)
    return _issue(user, session=uuid4().hex, device=device)


def ensure_not_last_admin(user):
    """À appeler dans une transaction. Verrouille les administrateurs pendant la vérification."""
    admins = User.objects.select_for_update().filter(role=Role.ADMIN, is_active=True)
    if {admin.pk for admin in admins} == {user.pk}:
        raise ValidationError("Il faut garder au moins un administrateur actif.")


@transaction.atomic
def change_role(user_id, new_role, reason, changed_by, level="") -> User:
    """Seul chemin pour changer un rôle : il écrit toujours le journal.

    Un dirigeant dirige sa communauté du moment, ou la bergerie ou le district de celle-ci.
    """
    user = User.objects.select_for_update().get(pk=user_id)
    if {user.role, new_role} & set(ADMINS) and not changed_by.is_main_administrator:
        raise PermissionDenied(
            "Seul l'administrateur principal peut nommer ou retirer un administrateur."
        )
    place = user.community if new_role == Role.DIRIGEANT else None
    level = (level or Level.COMMUNITY) if new_role == Role.DIRIGEANT else ""
    if level == Level.FLOCK and not (place and place.flock_id):
        raise ValidationError({"level": "La communauté de ce membre n'a pas de bergerie."})
    if (user.role, user.level, user.led_community) == (new_role, level, place):
        raise ValidationError({"role": "Ce membre a déjà ce rôle."})
    if new_role != Role.CHORISTE and not (user.is_active and user.email_verified_at):
        raise ValidationError({"role": "Ce compte doit être actif et son e-mail vérifié."})
    if user.role == Role.ADMIN:
        ensure_not_last_admin(user)
    RoleChange.objects.create(
        user=user,
        old_role=user.role,
        new_role=new_role,
        level=level,
        reason=reason,
        changed_by=changed_by,
    )
    logger.info("Rôle %s → %s pour %s par %s", user.role, new_role, user.pk, changed_by.pk)
    user.role, user.level, user.led_community = new_role, level, place
    user.save(update_fields=["role", "level", "led_community"])
    if new_role != Role.CHORISTE:
        # Nommé directement : sa demande n'attend plus.
        for waiting in user.leader_requests.filter(status=LeaderRequest.Status.PENDING):
            leaders.close(waiting, LeaderRequest.Status.ACCEPTED, changed_by)
    return user
