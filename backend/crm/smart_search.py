"""Shared, non-mutating search normalization for CRM list endpoints.

The database keeps the original values.  This module only normalizes the
incoming query and builds bounded server-side predicates for authorized
querysets.  It deliberately avoids approximate matching for identifiers,
dates and phone numbers.
"""
from __future__ import annotations

import re
import unicodedata
from datetime import date

from django.db.models import Case, IntegerField, Q, Value, When
from rest_framework import filters


_DIGITS = str.maketrans(
    "٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹",
    "01234567890123456789",
)
_ARABIC_EQUIVALENTS = {
    "أ": "ا", "إ": "ا", "آ": "ا", "ٱ": "ا", "ٲ": "ا", "ٳ": "ا",
    "ى": "ي", "ئ": "ي", "ؤ": "و", "ة": "ه", "ۀ": "ه",
}
_ZERO_WIDTH = re.compile(r"[\u061c\u200b-\u200f\u202a-\u202e\ufeff]")
_SEPARATORS = re.compile(r"[\s+\-_–—/\\.,،؛:()\[\]{}]+")


def normalize_search_text(value: object) -> str:
    """Return a comparison form while preserving the source value."""
    text = unicodedata.normalize("NFKC", str(value or "")).translate(_DIGITS)
    text = _ZERO_WIDTH.sub("", text).replace("ـ", "")
    text = "".join(_ARABIC_EQUIVALENTS.get(char, char) for char in text)
    text = "".join(char for char in unicodedata.normalize("NFKD", text)
                   if unicodedata.category(char) != "Mn")
    text = text.casefold()
    text = _SEPARATORS.sub(" ", text)
    return " ".join(text.split())


def phone_search_digits(value: object) -> str:
    text = unicodedata.normalize("NFKC", str(value or "")).translate(_DIGITS)
    return "".join(char for char in text if char.isdigit())


def parse_search_date(value: object) -> date | None:
    """Parse unambiguous supported dates; return None for invalid/ambiguous input."""
    text = unicodedata.normalize("NFKC", str(value or "")).translate(_DIGITS)
    text = re.sub(r"[./\\\-\s]+", "-", text.strip())
    parts = text.split("-")
    try:
        if len(parts) != 3:
            return None
        if len(parts[0]) == 4:
            year, month, day = map(int, parts)
        elif len(parts[2]) == 4:
            day, month, year = map(int, parts)
        else:
            return None
        return date(year, month, day)
    except (TypeError, ValueError):
        return None


def _variants(query: str) -> list[str]:
    normalized = normalize_search_text(query)
    if not normalized:
        return []
    values = {normalized}
    # Compound Arabic names can be written with or without a space.
    if " " in normalized:
        values.add(normalized.replace(" ", ""))
    else:
        # Support stored compound-name spacing when the query omits it.
        values.update(normalized[:index] + " " + normalized[index:]
                      for index in range(1, len(normalized)))
    return sorted(values, key=lambda item: (len(item) != len(normalized), len(item)))[:80]


def _one_edit_pattern(token):
    """One insertion/deletion/substitution/transposition; never fuzzy digits."""
    if not 4 <= len(token) <= 32 or not token.isalpha():
        return None
    letter = r"[A-Za-z\u00c0-\u024f\u0621-\u064a]"
    chars = [_comparison_character(char) for char in token]
    alternatives = {"".join(chars)}
    for i in range(len(chars)):
        if len(chars) > 4:
            alternatives.add("".join(chars[:i] + chars[i + 1:]))
        alternatives.add("".join(chars[:i]) + letter + "".join(chars[i + 1:]))
        if i + 1 < len(chars):
            alternatives.add("".join(chars[:i] + [chars[i + 1], chars[i]] + chars[i + 2:]))
    for i in range(len(chars) + 1):
        alternatives.add("".join(chars[:i]) + letter + "".join(chars[i:]))
    boundary = r"[^A-Za-z0-9\u00c0-\u024f\u0621-\u064a]"
    return r"(^|" + boundary + r")(?:" + "|".join(sorted(alternatives)) + r")($|" + boundary + r")"


_IGNORABLE = r"[\s+_./\\,،؛:()\[\]{}\-ـ\u064b-\u065f\u200b-\u200f\ufeff]*"
_FORMS = {}
for _char in (chr(value) for value in list(range(0xC0, 0x180)) + list(range(0x600, 0x700))):
    _normalized = normalize_search_text(_char)
    if len(_normalized) == 1 and _normalized.isalpha():
        _FORMS.setdefault(_normalized, set()).add(_char)


def _comparison_character(char):
    forms = _FORMS.get(char, set()) | {char}
    return '[' + ''.join(re.escape(item) for item in sorted(forms)) + ']' + _IGNORABLE


def _normalized_pattern(text):
    return ''.join(_comparison_character(char) for char in text if char != ' ')


class SmartSearchFilter(filters.BaseFilterBackend):
    """DRF backend used by all searchable CRM lists."""

    def filter_queryset(self, request, queryset, view):
        raw = request.query_params.get(self.search_param)
        if not raw or not raw.strip():
            return queryset
        if getattr(queryset.query.annotations.get('_smart_search_applied'), 'value', None) == raw:
            return queryset
        fields = getattr(view, "search_fields", ())
        variants = _variants(raw)
        if not variants:
            return queryset
        normalized = normalize_search_text(raw)
        conditions = Q()
        textual_fields = [field.lstrip("=^$") for field in fields
                          if field.rsplit("__", 1)[-1] not in {"phone", "id", "visit_date"}]
        parsed_date = parse_search_date(raw)
        date_fields = [field.lstrip('=^$') for field in fields if field.endswith('visit_date')]
        if parsed_date and date_fields:
            date_conditions = Q()
            for field in date_fields:
                date_conditions |= Q(**{field: parsed_date})
            return queryset.filter(date_conditions).alias(_smart_search_applied=Value(raw)).distinct()
        for field in fields:
            field = field.lstrip("=^$")
            if field.rsplit("__", 1)[-1] == "phone":
                digits = phone_search_digits(raw)
                if digits and not any(char.isalpha() for char in raw):
                    # Match formatting characters between digits while keeping
                    # digit order and meaningful leading zeroes exact.
                    separator = r"[^0-9٠-٩۰-۹]*"
                    pattern = separator.join('[' + digit + chr(0x660+int(digit)) + chr(0x6f0+int(digit)) + ']' for digit in digits)
                    conditions |= Q(**{f"{field}__iregex": pattern})
                continue
            if field.endswith("visit_date"):
                if parsed_date:
                    conditions |= Q(**{field: parsed_date})
                continue
            pattern = _one_edit_pattern(normalized)
            if pattern and field in textual_fields:
                conditions |= Q(**{f"{field}__iregex": pattern})
            if any(char.isdigit() for char in normalized):
                conditions |= Q(**{f"{field}__icontains": normalized})
            else:
                conditions |= Q(**{f"{field}__iregex": _normalized_pattern(normalized)})
        tokens = normalized.split()
        plain_tokens = None
        if len(tokens) > 1 and not any(char.isdigit() for char in normalized):
            token_conditions = Q()
            plain_tokens = Q()
            for token in tokens:
                one_token = Q()
                plain_token = Q()
                for field in textual_fields:
                    pattern = _one_edit_pattern(token)
                    if pattern:
                        one_token |= Q(**{f"{field}__iregex": pattern})
                    one_token |= Q(**{f"{field}__iregex": _normalized_pattern(token)})
                    plain_token |= Q(**{f"{field}__iregex": _normalized_pattern(token)})
                token_conditions &= one_token
                plain_tokens &= plain_token
            conditions |= token_conditions
        if normalized and normalized.split()[0].isalpha() and len(normalized.split()[0]) >= 4:
            # Any one-edit match retains at least one of the first two letters.
            # This cheap necessary predicate avoids compiling/evaluating large
            # edit expressions on rows with no plausible textual match.
            probe_letters = set()
            for char in normalized.split()[0][:2]:
                probe_letters.update(_FORMS.get(char, set()) | {char})
            probe = '[' + ''.join(re.escape(char) for char in sorted(probe_letters)) + ']'
            plausible = Q()
            for field in textual_fields:
                plausible |= Q(**{f'{field}__iregex': probe})
            conditions = plausible & conditions
        queryset = queryset.filter(conditions).distinct()
        # Exact and prefix matches sort before the controlled edit variants.
        rank = Case(
            *[
                When(**{f"{field.lstrip('=^$')}__exact": raw.strip()}, then=Value(0))
                for field in textual_fields
            ] + [
                When(**{f"{field}__iregex": '^' + _normalized_pattern(normalized) + '$'}, then=Value(1))
                for field in textual_fields
            ] + [
                When(**{f"{field}__istartswith": normalized}, then=Value(2))
                for field in textual_fields
            ] + [
                When(**{f"{field}__iregex": _normalized_pattern(normalized)}, then=Value(3))
                for field in textual_fields
            ] + ([When(plain_tokens, then=Value(4))] if plain_tokens is not None else []),
            default=Value(5),
            output_field=IntegerField(),
        )
        queryset = queryset.alias(_smart_search_applied=Value(raw)).annotate(_smart_search_rank=rank)
        # An explicitly selected classification sort is a user-directed
        # primary order.  Leave the rank annotation available for diagnostics,
        # but let StableOrderingFilter apply the global classification order.
        if _classification_ordering_requested(request, view):
            return queryset
        return queryset.order_by("_smart_search_rank", *getattr(view, "ordering", ["id"]))

    search_param = "search"


class StableOrderingFilter(filters.OrderingFilter):
    """Keep pagination deterministic when a user selects a non-unique field."""

    def filter_queryset(self, request, queryset, view):
        if _classification_ordering_requested(request, view):
            return classification_ordering(queryset, request)
        return super().filter_queryset(request, queryset, view)

    def get_ordering(self, request, queryset, view):
        ordering = list(super().get_ordering(request, queryset, view) or [])
        if "_smart_search_rank" in queryset.query.annotations:
            ordering.insert(0, "_smart_search_rank")
        if not any(item.lstrip("-") == "id" for item in ordering):
            ordering.append("id")
        return ordering


def _classification_ordering_requested(request, view):
    """Return whether a customer list explicitly requested classification order."""
    if not getattr(view, "customer_classification_ordering", False):
        return False
    raw = request.query_params.get("ordering", "")
    first = raw.split(",", 1)[0].strip()
    return first.lstrip("-") == "rating"


def classification_ordering(queryset, request):
    """Apply the complete, deterministic customer classification ordering."""
    raw = request.query_params.get("ordering", "")
    descending = raw.split(",", 1)[0].strip().startswith("-")
    direction = "-" if descending else ""
    rank = Case(
        When(rating="A+", then=Value(0)),
        When(rating="A", then=Value(1)),
        When(rating="B", then=Value(2)),
        When(rating="C", then=Value(3)),
        # Null and legacy blank values are intentionally both Unrated.
        default=Value(4),
        output_field=IntegerField(),
    )
    return queryset.annotate(_classification_order=rank).order_by(
        f"{direction}_classification_order",
        f"{direction}name",
        f"{direction}id",
    )


def normalize_area_name(value: object) -> str:
    return normalize_search_text(value).replace("ال", "", 1) if value else ""
