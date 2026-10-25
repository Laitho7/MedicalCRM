"""Create-only ORM service. Caller owns approval, backup and retry authorization."""
import hashlib
import json
import re
import unicodedata
from django.apps import apps
from django.core.exceptions import ValidationError
from django.db import connection, transaction
from .models import Doctor, Pharmacy, RATING_CHOICES, RATING_UNRATED, OPERATIONAL_STATUS_ACTIVE

MODELS = {'doctor': Doctor, 'pharmacy': Pharmacy}

def norm(value):
    text = unicodedata.normalize('NFKC', str(value or '')).casefold().translate(str.maketrans('أإآىة', 'ااايه'))
    text = ''.join(c for c in text if unicodedata.category(c) not in {'Mn', 'Cf'})
    return ' '.join(re.sub(r'[^\w]+', ' ', text).split())

def phone(value):
    return ''.join(str(unicodedata.digit(c)) for c in str(value or '') if c.isdecimal())

def possible_match(row, other):
    a, b = phone(row.get('source_phone')), phone(other.get('phone'))
    x, y = set(norm(row['source_name']).split()), set(norm(other['name']).split())
    similarity = len(x & y) / max(1, min(len(x), len(y)))
    return (bool(a and b and min(len(a), len(b)) >= 7 and a[-7:] == b[-7:])
            or similarity >= .9
            or (similarity >= .75 and (norm(row.get('source_area')) == norm(other.get('area__name'))
                or len(set(norm(row.get('source_address')).split()) & set(norm(other.get('address')).split())) >= 2)))

def prepared_instance(row):
    model = MODELS[row['customer_type']]
    rating = row.get('rating')
    if rating not in dict(RATING_CHOICES) or rating != row.get('proposed_rating'):
        raise ValidationError('Explicit frozen rating required; default rating must never be inferred.')
    if rating == RATING_UNRATED:
        rating = RATING_UNRATED
    for key in ('representative_id', 'area_id'):
        if type(row.get(key)) is not int or row[key] <= 0:
            raise ValidationError(f'Missing frozen {key}')
    values = dict(name=row['source_name'], representative_id=row['representative_id'], area_id=row['area_id'],
                  rating=rating, operational_status=OPERATIONAL_STATUS_ACTIVE,
                  phone=row.get('source_phone') or None, address=row.get('source_address') or None)
    if model is Doctor:
        values['specialty'] = row.get('source_specialty') or None
    for field in model._meta.concrete_fields:
        if (not field.primary_key and not field.null and not field.has_default()
            and not field.has_db_default() and field.attname not in values):
            raise ValidationError(f'Required field without approved value/default: {field.name}')
    obj = model(**values)
    # null=True/default=None is intentional, although blank=False rejects it in forms.
    allowed_nulls = [f.name for f in model._meta.concrete_fields if f.null and getattr(obj, f.attname) is None]
    obj.full_clean(exclude=allowed_nulls)
    obj.validate_constraints()  # do not skip constraints involving nullable fields
    return obj

def protected_snapshot(exclude=()):
    """All CRM/auth records including report content/dates and automatic M2M tables."""
    excluded = set(exclude)
    result = {}
    for model in apps.get_models(include_auto_created=True):
        if model._meta.app_label not in {'crm', 'auth'}:
            continue
        query = model.objects.order_by('pk').values()
        digest = hashlib.sha256()
        count = 0
        for record in query.iterator():
            if (model._meta.label_lower, record[model._meta.pk.attname]) in excluded:
                continue
            digest.update(json.dumps(record, sort_keys=True, default=str, ensure_ascii=False).encode())
            digest.update(b'\n')
            count += 1
        result[model._meta.label_lower] = {'count': count, 'sha256': digest.hexdigest()}
    return result

def create_atomic(rows, before_write=None):
    with transaction.atomic():
        if connection.vendor == 'postgresql':
            with connection.cursor() as cursor:
                cursor.execute('SET TRANSACTION ISOLATION LEVEL SERIALIZABLE')
                tables = sorted({m._meta.db_table for m in apps.get_models(include_auto_created=True) if m._meta.app_label in {'crm', 'auth'}})
                cursor.execute('LOCK TABLE ' + ','.join(connection.ops.quote_name(t) for t in tables) + ' IN SHARE ROW EXCLUSIVE MODE')
                cursor.execute("SELECT 1 FROM django_migrations WHERE app='crm' AND name='0020_unrated_customer_rating'")
                if cursor.fetchone() is None:
                    raise ValidationError('UNRATED migration is not recorded as applied.')
                for model in MODELS.values():
                    columns = connection.introspection.get_table_description(cursor, model._meta.db_table)
                    known = {f.column for f in model._meta.concrete_fields}
                    for column in columns:
                        if column.name not in known and not column.null_ok and column.default is None:
                            raise ValidationError(f'Unmapped required database field: {model._meta.db_table}.{column.name}')
        before = protected_snapshot()
        objects, exclusions = [], []
        for row in rows:
            try:
                obj = prepared_instance(row)
                for live in type(obj).objects.values('name', 'phone', 'address', 'area__name'):
                    if possible_match(row, live):
                        raise ValidationError('Possible existing identity; creation excluded.')
                for prior in rows[:len(objects)]:
                    if prior['customer_type'] == row['customer_type'] and possible_match(row, {'name': prior['source_name'], 'phone': prior.get('source_phone')}):
                        raise ValidationError('Possible duplicate within source set.')
                objects.append(obj)
            except (ValidationError, KeyError) as exc:
                exclusions.append({'review_row_id': row.get('review_row_id'), 'reason': str(exc)})
        if exclusions:
            raise ValidationError(json.dumps({'excluded_missing_or_conflicting_fields': exclusions}))
        if before_write:
            before_write(before)
        created = []
        for row, obj in zip(rows, objects):
            obj.save(force_insert=True)
            created.append({'review_row_id': row['review_row_id'], 'model': obj._meta.label_lower, 'id': obj.pk,
                            'fields': {f.attname: getattr(obj, f.attname) for f in obj._meta.concrete_fields}})
        excluded = {(r['model'], r['id']) for r in created}
        if protected_snapshot(excluded) != before:
            raise RuntimeError('Existing/operational records changed; transaction rolled back.')
        for obj in objects:
            stored = type(obj).objects.get(pk=obj.pk)
            if any(getattr(stored, f.attname) != getattr(obj, f.attname) for f in obj._meta.concrete_fields):
                raise RuntimeError('Created fields failed verification; rollback.')
    return before, created
