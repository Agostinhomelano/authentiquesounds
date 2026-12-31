import re
from datetime import timedelta

import pytest
from django.core import mail
from django.core.cache import cache
from django.utils import timezone
from rest_framework.test import APIClient

from accounts.models import EmailCode, Role, User
from organizations.models import ApostolicField, Community, District, Flock, Ministry

PASSWORD = "Violon-et-basse-42"


@pytest.fixture(autouse=True)
def fast_and_isolated(settings, tmp_path):
    settings.PASSWORD_HASHERS = ["django.contrib.auth.hashers.MD5PasswordHasher"]
    settings.MEDIA_ROOT = str(tmp_path)
    # Jamais les vrais fichiers en ligne, même si le .env de ce PC les connaît.
    settings.STORAGES = {
        **settings.STORAGES,
        "default": {"BACKEND": "media.storages.LocalStorage"},
    }
    cache.clear()  # compteurs de limitation


@pytest.fixture
def church(db):
    field = ApostolicField.objects.create(name="Kinshasa")
    ngafula = District.objects.create(name="Mont Ngafula", field=field)
    lemba = District.objects.create(name="Lemba", field=field)
    flock = Flock.objects.create(name="Nord", district=ngafula)
    community = Community.objects.create(name="Cité Verte", district=ngafula, flock=flock)
    return dict(field=field, ngafula=ngafula, lemba=lemba, flock=flock, community=community)


@pytest.fixture
def make_user(church):
    def make(email, role=Role.CHORISTE, **extra):
        fields = dict(
            nom="Kabongo",
            prenom="Esther",
            sex="F",
            community=church["community"],
            email_verified_at=timezone.now(),
        )
        return User.objects.create_user(email, PASSWORD, role=role, **{**fields, **extra})

    return make


@pytest.fixture
def api():
    return APIClient()


@pytest.fixture
def as_user():
    def client(user):
        c = APIClient()
        c.force_authenticate(user)
        return c

    return client


@pytest.fixture
def signup(church):
    ministry = Ministry.objects.get(label="Diacre")

    def data(**extra):
        base = dict(
            email="esther@exemple.cd",
            password=PASSWORD,
            nom="Kabongo",
            postnom="Tshibola",
            prenom="Esther",
            sex="F",
            phone="0820 555 027",
            community=str(church["community"].id),
        )
        return {**base, **extra}

    data.ministry = str(ministry.id)
    return data


def last_code():
    return re.search(r"\b\d{6}\b", mail.outbox[-1].body)[0]


def age_codes(**delta):
    """Fait vieillir les codes, pour passer le délai entre deux envois."""
    shift = timedelta(**delta)
    for code in EmailCode.objects.all():
        code.created_at -= shift
        code.expires_at -= shift
        code.save()
