import re
import unicodedata
from difflib import SequenceMatcher


def normalize(value: str) -> str:
    """« Grâce  Infinie ! » devient « grace infinie » : sans accents, casse ni ponctuation."""
    value = value.replace("œ", "oe").replace("Œ", "oe").replace("æ", "ae").replace("Æ", "ae")
    value = unicodedata.normalize("NFKD", value.casefold())
    value = "".join(c for c in value if not unicodedata.combining(c))
    return " ".join(re.findall(r"\w+", value))


def similarity(a: str, b: str) -> float:
    """Ressemblance de deux textes déjà normalisés, de 0 à 1."""
    matcher = SequenceMatcher(None, a, b, autojunk=False)
    # Les deux premiers calculs sont des majorants rapides.
    if matcher.real_quick_ratio() < 0.6 or matcher.quick_ratio() < 0.6:
        return 0.0
    return matcher.ratio()
