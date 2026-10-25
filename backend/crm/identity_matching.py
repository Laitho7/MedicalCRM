"""Pure conservative identity matching shared by preflight and ORM apply."""
from __future__ import annotations

import re
import unicodedata

_ARABIC_MAP = str.maketrans({
    "أ": "ا", "إ": "ا", "آ": "ا", "ٱ": "ا", "ى": "ي", "ة": "ه",
    "ئ": "ي", "ؤ": "و",
})


def normalize(value) -> str:
    text = unicodedata.normalize("NFKC", str(value or "")).casefold().translate(_ARABIC_MAP)
    text = "".join(c for c in text if unicodedata.category(c) not in {"Mn", "Cf"})
    return " ".join(re.sub(r"[^\w]+", " ", text).split())


def normalize_phone(value) -> str:
    return "".join(str(unicodedata.digit(c)) for c in str(value or "") if c.isdecimal())


def _value(record: dict, *keys):
    for key in keys:
        if key in record:
            return record.get(key)
    return None


def name_similarity(source: dict, other: dict) -> float:
    left = set(normalize(_value(source, "source_name", "name")).split())
    right = set(normalize(_value(other, "name", "source_name")).split())
    return len(left & right) / max(1, min(len(left), len(right)))


def possible_match(source: dict, other: dict) -> bool:
    """The exact identity predicate used by both the read-only preflight and apply."""
    source_phone = normalize_phone(_value(source, "source_phone", "phone"))
    other_phone = normalize_phone(_value(other, "phone", "source_phone"))
    similarity = name_similarity(source, other)
    source_area = normalize(_value(source, "source_area", "area"))
    other_area = normalize(_value(other, "area__name", "area"))
    source_address = set(normalize(_value(source, "source_address", "address")).split())
    other_address = set(normalize(_value(other, "address", "source_address")).split())
    return (
        bool(source_phone and other_phone and min(len(source_phone), len(other_phone)) >= 7
             and source_phone[-7:] == other_phone[-7:])
        or similarity >= 0.9
        or (similarity >= 0.75 and (source_area == other_area
            or len(source_address & other_address) >= 2))
    )
