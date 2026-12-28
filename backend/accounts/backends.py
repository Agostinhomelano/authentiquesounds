import logging
from datetime import timedelta

from django.contrib.auth.backends import BaseBackend
from django.db.models import F
from django.utils import timezone

from .models import User

logger = logging.getLogger("authentic_sounds.security")

MAX_FAILURES = 5
LOCK_DURATION = timedelta(minutes=15)


class EmailBackend(BaseBackend):
    """Connexion par e-mail, avec blocage après 5 échecs. Sert à l'API et à /admin/."""

    def authenticate(self, request, username=None, password=None, **kwargs):
        email = username or kwargs.get("email")
        if not email or not password:
            return None
        user = User.objects.filter(email=email.strip().lower()).first()
        if user is None:
            User().set_password(password)  # même durée que pour un compte existant
            return None
        valid = user.check_password(password)
        if user.locked_until and user.locked_until > timezone.now():
            return None
        if not valid:
            self._record_failure(user)
            return None
        if user.failed_logins or user.locked_until:
            User.objects.filter(pk=user.pk).update(failed_logins=0, locked_until=None)
        return user if user.is_active else None

    def _record_failure(self, user):
        # Mise à jour directe : un échec ne doit pas changer row_version.
        User.objects.filter(pk=user.pk).update(failed_logins=F("failed_logins") + 1)
        locked = User.objects.filter(pk=user.pk, failed_logins__gte=MAX_FAILURES).update(
            failed_logins=0, locked_until=timezone.now() + LOCK_DURATION
        )
        if locked:
            logger.warning("Compte bloqué après %s échecs : %s", MAX_FAILURES, user.pk)

    def get_user(self, user_id):
        return User.objects.filter(pk=user_id, is_active=True).first()
