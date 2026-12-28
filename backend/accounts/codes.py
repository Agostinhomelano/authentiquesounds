"""Création et vérification des codes reçus par e-mail."""

import logging
import math
import secrets
from datetime import timedelta

from django.core.mail import send_mail
from django.db import transaction
from django.utils import timezone
from django.utils.crypto import constant_time_compare, salted_hmac
from rest_framework.exceptions import APIException, Throttled

from .models import EmailCode

logger = logging.getLogger("authentic_sounds.email")

LIFETIME = timedelta(minutes=10)
COOLDOWN = timedelta(seconds=60)
MAX_PER_HOUR = 5
MAX_ATTEMPTS = 5

Purpose = EmailCode.Purpose

MESSAGES = {
    Purpose.VERIFY: (
        "Ton code Authentic Sounds",
        "Bienvenue sur Authentic Sounds.\n\nTon code de confirmation : {code}\n\n"
        "Il est valable 10 minutes. Ne le donne à personne.\n"
        "Si tu n'as pas créé de compte, ignore ce message.",
    ),
    Purpose.RESET: (
        "Ton nouveau mot de passe Authentic Sounds",
        "Ton code pour choisir un nouveau mot de passe : {code}\n\n"
        "Il est valable 10 minutes. Ne le donne à personne.\n"
        "Si tu n'as rien demandé, ignore ce message : ton mot de passe ne change pas.",
    ),
}
ALREADY_REGISTERED = (
    "Tu as déjà un compte Authentic Sounds",
    "Une inscription vient d'être demandée avec ton adresse, mais tu as déjà un compte.\n\n"
    "Connecte-toi, ou choisis « Mot de passe oublié » si besoin.\n"
    "Si ce n'est pas toi, ignore ce message : rien n'a changé.",
)


class EmailUnavailable(APIException):
    status_code = 503
    default_detail = "L'e-mail n'a pas pu partir. Réessaie dans quelques minutes."
    default_code = "email_unavailable"


def _hash(challenge_id, code):
    return salted_hmac(
        "accounts.email_code", f"{challenge_id}:{code}", algorithm="sha256"
    ).hexdigest()


def send(email, subject, body):
    try:
        send_mail(subject, body, None, [email])
    except Exception as error:
        logger.exception("Échec d'envoi d'un e-mail")
        raise EmailUnavailable from error


def check_rate(email):
    """Une minute entre deux envois, cinq par heure. Protège aussi le quota gratuit."""
    now = timezone.now()
    recent = list(
        EmailCode.objects.filter(email=email, created_at__gt=now - timedelta(hours=1))
        .order_by("-created_at")
        .values_list("created_at", flat=True)[:MAX_PER_HOUR]
    )
    if len(recent) == MAX_PER_HOUR:
        raise Throttled(wait=math.ceil((recent[-1] + timedelta(hours=1) - now).total_seconds()))
    if recent and recent[0] > now - COOLDOWN:
        raise Throttled(wait=math.ceil((recent[0] + COOLDOWN - now).total_seconds()))


def issue(email, purpose, user) -> tuple[EmailCode, str]:
    """Crée un code et annule les précédents. L'appelant envoie l'e-mail après la transaction."""
    now = timezone.now()
    EmailCode.objects.filter(created_at__lt=now - timedelta(days=1)).delete()
    EmailCode.objects.filter(email=email, purpose=purpose, expires_at__gt=now).update(
        expires_at=now
    )
    code = f"{secrets.randbelow(1_000_000):06d}"
    challenge = EmailCode(email=email, user=user, purpose=purpose, expires_at=now + LIFETIME)
    challenge.code_hash = _hash(challenge.id, code)
    challenge.save()
    return challenge, code


def send_code(challenge, code):
    if challenge.user_id:
        subject, body = MESSAGES[challenge.purpose]
        send(challenge.email, subject, body.format(code=code))


def consume(challenge_id, code, purpose):
    """Renvoie le compte si le code est bon, sinon None. Un code ne sert qu'une fois."""
    with transaction.atomic():
        challenge = (
            EmailCode.objects.select_for_update(of=("self",))
            .select_related("user")
            .filter(
                id=challenge_id,
                purpose=purpose,
                expires_at__gt=timezone.now(),
                attempts__lt=MAX_ATTEMPTS,
            )
            .first()
        )
        if challenge is None:
            return None
        if not constant_time_compare(challenge.code_hash, _hash(challenge.id, code)):
            challenge.attempts += 1
            challenge.save(update_fields=["attempts"])
            return None
        challenge.expires_at = timezone.now()
        challenge.save(update_fields=["expires_at"])
        return challenge.user
