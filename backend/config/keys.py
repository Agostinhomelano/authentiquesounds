"""Clés de signature des jetons.

Le Cloud garde la clé privée. Un serveur local n'aura que la clé publique :
il pourra vérifier un jeton, jamais en créer un.
"""

from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from django.core.exceptions import ImproperlyConfigured


def load_jwt_keys(path: Path, create: bool) -> tuple[str, str]:
    if not path.exists():
        if not create:
            raise ImproperlyConfigured(f"Clé de signature introuvable : {path}")
        key = ec.generate_private_key(ec.SECP256R1())
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(
            key.private_bytes(
                serialization.Encoding.PEM,
                serialization.PrivateFormat.PKCS8,
                serialization.NoEncryption(),
            )
        )
    private = path.read_bytes()
    public = serialization.load_pem_private_key(private, password=None).public_key()
    return private.decode(), public.public_bytes(
        serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo
    ).decode()
