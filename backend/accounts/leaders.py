"""Demandes pour devenir dirigeant : qui les voit, qui y répond."""

from django.db import transaction
from django.db.models import Q
from django.utils import timezone
from rest_framework.exceptions import NotFound, ValidationError

from .models import LeaderRequest, Level, Role, User

Status = LeaderRequest.Status


def _within(leader):
    """Les membres de la communauté, de la bergerie ou du district qu'il dirige."""
    place = leader.led_community
    if leader.role != Role.DIRIGEANT or place is None:
        return None
    if leader.level == Level.DISTRICT:
        return Q(user__community__district=place.district_id)
    if leader.level == Level.FLOCK:
        return Q(user__community__flock=place.flock_id) if place.flock_id else None
    return Q(user__community=place)


def visible_to(actor):
    """Jamais sa propre demande, ni celle d'un compte bloqué ou sans e-mail confirmé."""
    requests = LeaderRequest.objects.filter(
        user__is_active=True, user__email_verified_at__isnull=False
    ).exclude(user=actor)
    if actor.is_administrator:
        return requests
    within = _within(actor) if actor.is_active else None
    return requests.none() if within is None else requests.filter(within)


def close(request, status, actor=None, reason=""):
    request.status, request.reason = status, reason
    request.decided_by, request.decided_at = actor, timezone.now()
    request.community = request.user.community
    request.save()


@transaction.atomic
def ask(user, message=""):
    """Une seule demande à la fois : la répéter rend la même."""
    user = User.objects.select_for_update().get(pk=user.pk)
    if user.role != Role.CHORISTE:
        raise ValidationError("Tu as déjà les droits de dirigeant.")
    if user.community is None:
        raise ValidationError("Choisis d'abord ta communauté dans ton compte.")
    waiting = user.leader_requests.filter(status=Status.PENDING).first()
    return waiting or LeaderRequest.objects.create(user=user, message=message)


@transaction.atomic
def cancel(user):
    User.objects.select_for_update().get(pk=user.pk)
    for waiting in user.leader_requests.filter(status=Status.PENDING):
        waiting.message = ""  # abandonnée : ce que la personne avait écrit ne sert plus
        close(waiting, Status.CANCELLED, user)


@transaction.atomic
def answer(request_id, actor, accept, reason=""):
    from .services import change_role

    # Le membre d'abord : sa communauté et son rôle ne bougent plus pendant la réponse.
    User.objects.select_for_update().filter(leader_requests=request_id).first()
    request = visible_to(actor).select_related("user__community").filter(pk=request_id).first()
    if request is None:
        raise NotFound
    if request.status != Status.PENDING:
        raise ValidationError("Cette demande a déjà reçu une réponse.")
    if accept and request.user.community is None:
        raise ValidationError("Ce membre n'a pas encore de communauté.")
    close(request, Status.ACCEPTED if accept else Status.REFUSED, actor, reason)
    if accept:
        change_role(request.user_id, Role.DIRIGEANT, "Demande acceptée", actor)
    return request
