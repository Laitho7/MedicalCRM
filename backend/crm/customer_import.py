from collections import defaultdict
from io import BytesIO
from pathlib import Path
from xml.etree.ElementTree import ParseError
from zipfile import BadZipFile, LargeZipFile, ZipFile

from django.db import connection, transaction
from openpyxl import load_workbook
from openpyxl.utils.exceptions import InvalidFileException
from rest_framework import serializers

from .models import Area, Doctor, Pharmacy, Representative
from .serializers import DoctorSerializer, PharmacySerializer


MAX_UPLOAD_SIZE = 10 * 1024 * 1024
MAX_EXPANDED_SIZE = 50 * 1024 * 1024
MAX_ZIP_MEMBERS = 10_000
MAX_DATA_ROWS_PER_SHEET = 10_000

# Serializes this import subsystem across PostgreSQL transactions. This value is
# stable so every application process and worker contends for the same lock.
CUSTOMER_IMPORT_ADVISORY_LOCK_KEY = 0x4D4352494D505254

SHEETS = {
    "Pharmacies": {
        "serializer": PharmacySerializer,
        "required": {"name", "area", "representative_username"},
        "columns": [
            "name", "pharmacist_name", "phone", "rating", "area", "address",
            "representative_username", "is_supportive",
            "interested_in_social_media", "not_supportive_reason",
        ],
    },
    "Doctors": {
        "serializer": DoctorSerializer,
        "required": {"name", "area", "representative_username"},
        "columns": [
            "name", "specialty", "phone", "rating", "area", "address",
            "representative_username", "nearest_pharmacy_name",
            "nearest_pharmacy_area", "is_supportive",
            "interested_in_social_media", "not_supportive_reason",
        ],
    },
}


class ImportFileError(Exception):
    def __init__(self, message, column="file"):
        self.error = {"sheet": None, "row": None, "column": column, "message": message}
        super().__init__(message)


def _text(value):
    if value is None:
        return ""
    return str(value).strip()


def _key(value):
    return _text(value).casefold()


def _sheet_key(value):
    return _text(value)


def _boolean(value):
    if value is None or _text(value) == "":
        return False
    if isinstance(value, bool):
        return value
    normalized = _key(value)
    if normalized in {"true", "yes", "y", "1"}:
        return True
    if normalized in {"false", "no", "n", "0"}:
        return False
    raise ValueError("Enter true/false, yes/no, y/n, or 1/0.")


def _support_status(value):
    if value is None or _text(value) == "":
        return None
    return _boolean(value)


def _error(sheet, row, column, message):
    return {"sheet": sheet, "row": row, "column": column, "message": str(message)}


def _flatten_serializer_errors(sheet, row_number, detail):
    result = []
    for field, messages in detail.items():
        if isinstance(messages, dict):
            messages = [str(messages)]
        elif not isinstance(messages, (list, tuple)):
            messages = [messages]
        for message in messages:
            result.append(_error(sheet, row_number, field, message))
    return result


def _read_workbook(upload):
    if upload is None:
        raise ImportFileError("A workbook file is required.")
    name = Path(upload.name or "").name
    if Path(name).suffix.casefold() != ".xlsx":
        raise ImportFileError("Only .xlsx workbooks are supported.")
    size = getattr(upload, "size", None)
    if size == 0:
        raise ImportFileError("The uploaded workbook is empty.")
    if size is not None and size > MAX_UPLOAD_SIZE:
        raise ImportFileError("The workbook exceeds the 10 MB upload limit.")
    content = upload.read(MAX_UPLOAD_SIZE + 1)
    if not content:
        raise ImportFileError("The uploaded workbook is empty.")
    if len(content) > MAX_UPLOAD_SIZE:
        raise ImportFileError("The workbook exceeds the 10 MB upload limit.")
    try:
        with ZipFile(BytesIO(content)) as archive:
            if len(archive.infolist()) > MAX_ZIP_MEMBERS:
                raise ImportFileError("The workbook contains too many internal files.")
            expanded_size = sum(member.file_size for member in archive.infolist())
            if expanded_size > MAX_EXPANDED_SIZE:
                raise ImportFileError("The expanded workbook exceeds the 50 MB safety limit.")
            if archive.testzip() is not None:
                raise BadZipFile
        workbook = load_workbook(BytesIO(content), read_only=True, data_only=False)
    except ImportFileError:
        raise
    except (InvalidFileException, BadZipFile, LargeZipFile, ParseError, OSError, ValueError, KeyError, EOFError, RuntimeError):
        raise ImportFileError("The uploaded file is not a valid .xlsx workbook.")
    return name, workbook


def acquire_customer_import_lock():
    """Acquire the transaction-scoped PostgreSQL lock for customer imports.

    SQLite has no equivalent and is used only by the single-process local/test
    environment, so this intentionally becomes a no-op there.
    """
    if not connection.in_atomic_block:
        raise RuntimeError("Customer import lock must be acquired inside a transaction.")
    if connection.vendor == "postgresql":
        with connection.cursor() as cursor:
            cursor.execute("SELECT pg_advisory_xact_lock(%s)", [CUSTOMER_IMPORT_ADVISORY_LOCK_KEY])


class CustomerWorkbookImport:
    def __init__(self, upload):
        self.file_name, self.workbook = _read_workbook(upload)
        try:
            self.errors = []
            self.rows = {"pharmacies": [], "doctors": []}
            self._records = {"Pharmacies": [], "Doctors": []}
            self._areas = {}
            self._database_errors = []
            areas_by_key = defaultdict(list)
            for area in Area.objects.all():
                areas_by_key[_key(area.name)].append(area)
            for area_key, areas in areas_by_key.items():
                if len(areas) > 1:
                    self._database_errors.append(
                        _error(None, None, "area", f'Existing Areas are ambiguous for "{areas[0].name}".')
                    )
                else:
                    self._areas[area_key] = areas[0]
            self._new_area_names = {}
            self._representatives = defaultdict(list)
            for representative in Representative.objects.select_related("user"):
                self._representatives[_key(representative.user.username)].append(representative)
            self._existing_customers = {"Pharmacies": defaultdict(list), "Doctors": defaultdict(list)}
            for sheet, model in (("Pharmacies", Pharmacy), ("Doctors", Doctor)):
                for customer in model.objects.select_related("area", "representative__user"):
                    if customer.area and customer.representative:
                        identity = (
                            _key(customer.name),
                            _key(customer.area.name),
                            _key(customer.representative.user.username),
                        )
                        self._existing_customers[sheet][identity].append(customer)
        except Exception:
            self.workbook.close()
            raise

    def validate(self):
        try:
            self.errors.extend(self._database_errors)
            sheet_map = defaultdict(list)
            for title in self.workbook.sheetnames:
                sheet_map[_sheet_key(title)].append(title)
            for normalized, titles in sheet_map.items():
                if normalized not in SHEETS:
                    self.errors.append(_error(None, None, "worksheet", f'Unexpected worksheet "{titles[0]}".'))
                elif len(titles) > 1:
                    self.errors.append(_error(None, None, "worksheet", f'Duplicate normalized worksheet "{titles[0].strip()}".'))
            for required in SHEETS:
                matches = sheet_map[_sheet_key(required)]
                if not matches:
                    self.errors.append(_error(required, None, None, "Required worksheet is missing."))
                elif len(matches) == 1:
                    self._parse_sheet(required, self.workbook[matches[0]])

            self._mark_workbook_duplicates()
            self._validate_nearest_pharmacies()
            self._mark_invalid_rows()
            self._build_public_rows()
            summary = {}
            for sheet, key in (("Pharmacies", "pharmacies"), ("Doctors", "doctors")):
                public_rows = self.rows[key]
                summary[key] = {
                    "total": len(public_rows),
                    "ready": sum(row["status"] == "ready" for row in public_rows),
                    "existing": sum(row["status"] == "existing" for row in public_rows),
                }
            return {
                "success": not self.errors,
                "can_import": not self.errors,
                "file_name": self.file_name,
                "summary": summary,
                "new_areas": sorted(self._new_area_names.values(), key=str.casefold),
                "rows": self.rows,
                "errors": self.errors,
            }
        except (InvalidFileException, BadZipFile, ParseError, OSError, EOFError) as exc:
            raise ImportFileError("The uploaded file is not a valid .xlsx workbook.") from exc
        finally:
            self.workbook.close()

    def _parse_sheet(self, sheet_name, worksheet):
        config = SHEETS[sheet_name]
        iterator = worksheet.iter_rows()
        try:
            header_cells = next(iterator)
            raw_headers = tuple(cell.value for cell in header_cells)
        except StopIteration:
            raw_headers = ()
        headers = [_key(value) for value in raw_headers]
        while headers and not headers[-1]:
            headers.pop()
        seen = set()
        for index, header in enumerate(headers, 1):
            if not header:
                self.errors.append(_error(sheet_name, 1, None, f"Header in column {index} is blank."))
            elif header in seen:
                self.errors.append(_error(sheet_name, 1, header, "Duplicate header name."))
            seen.add(header)
        for header in headers:
            if header and header not in config["columns"]:
                self.errors.append(_error(sheet_name, 1, header, "Unsupported column."))
        for header in sorted(config["required"] - set(headers)):
            self.errors.append(_error(sheet_name, 1, header, "Required header is missing."))
        if self.errors and any(e["sheet"] == sheet_name and e["row"] == 1 for e in self.errors):
            return

        data_row_count = 0
        for row_number, cells in enumerate(iterator, 2):
            cells = cells[:len(headers)]
            values = tuple(cell.value for cell in cells)
            if not any(_text(value) for value in values):
                continue
            data_row_count += 1
            if data_row_count > MAX_DATA_ROWS_PER_SHEET:
                self.errors.append(_error(sheet_name, row_number, None, "Worksheet exceeds the 10,000 data-row limit."))
                break
            cell_errors = []
            for column, cell in zip(headers, cells):
                if cell.data_type == "f":
                    cell_errors.append(_error(sheet_name, row_number, column, "Formula cells are not allowed."))
                elif cell.data_type == "e":
                    cell_errors.append(_error(sheet_name, row_number, column, "Excel error cells are not allowed."))
            self.errors.extend(cell_errors)
            raw = dict(zip(headers, values))
            record = self._normalize_row(sheet_name, row_number, raw)
            record["errors"].extend(cell_errors)
            self._records[sheet_name].append(record)

    def _normalize_row(self, sheet, row_number, raw):
        config = SHEETS[sheet]
        data = {}
        record = {"row": row_number, "data": data, "errors": [], "status": "ready"}
        text_fields = set(config["columns"]) - {"is_supportive", "interested_in_social_media"}
        for field in text_fields:
            data[field] = _text(raw.get(field)) or None
        data["rating"] = data.get("rating") or "B"
        for field in ("is_supportive", "interested_in_social_media"):
            try:
                data[field] = (
                    _support_status(raw.get(field))
                    if field == "is_supportive"
                    else _boolean(raw.get(field))
                )
            except ValueError as exc:
                record["errors"].append(_error(sheet, row_number, field, exc))
                data[field] = None
        if data["is_supportive"] is True:
            data["not_supportive_reason"] = None

        for field in config["required"]:
            if not data.get(field):
                record["errors"].append(_error(sheet, row_number, field, "This field is required."))

        representative = None
        username = data.get("representative_username")
        if username:
            matches = self._representatives[_key(username)]
            if not matches:
                record["errors"].append(_error(sheet, row_number, "representative_username", "Representative does not exist."))
            elif len(matches) != 1:
                record["errors"].append(_error(sheet, row_number, "representative_username", "Representative username is ambiguous."))
            else:
                representative = matches[0]
                data["representative_username"] = representative.user.username
                if not representative.is_active:
                    record["errors"].append(_error(sheet, row_number, "representative_username", "Representative profile is inactive."))
                if not representative.user.is_active:
                    record["errors"].append(_error(sheet, row_number, "representative_username", "Representative user is inactive."))

        area = None
        if data.get("area"):
            area_key = _key(data["area"])
            area = self._areas.get(area_key)
            if area:
                data["area"] = area.name
            else:
                self._new_area_names.setdefault(area_key, data["area"])
                area = Area(name=data["area"])

        if sheet == "Doctors" and data.get("nearest_pharmacy_area") and not data.get("nearest_pharmacy_name"):
            record["errors"].append(_error(sheet, row_number, "nearest_pharmacy_area", "Nearest pharmacy area requires a nearest pharmacy name."))

        if representative and area:
            validation_data = {
                key: value for key, value in data.items()
                if key not in {"area", "representative_username", "nearest_pharmacy_name", "nearest_pharmacy_area"}
            }
            serializer = config["serializer"]()
            validated = {}
            field_errors = {}
            for field, value in validation_data.items():
                try:
                    validated[field] = serializer.fields[field].run_validation(value)
                except serializers.ValidationError as exc:
                    field_errors[field] = exc.detail
            if field_errors:
                record["errors"].extend(_flatten_serializer_errors(sheet, row_number, field_errors))
            else:
                validated.update({"representative": representative, "area": area})
                try:
                    serializer.validate(validated)
                except serializers.ValidationError as exc:
                    detail = exc.detail if isinstance(exc.detail, dict) else {"non_field_errors": exc.detail}
                    record["errors"].extend(_flatten_serializer_errors(sheet, row_number, detail))

        record["representative"] = representative
        record["area_key"] = _key(data.get("area"))
        record["identity"] = (_key(data.get("name")), record["area_key"], _key(username))
        if representative and data.get("name") and data.get("area"):
            existing_matches = self._existing_customers[sheet].get(record["identity"], [])
            if existing_matches:
                record["status"] = "existing"
                record["existing"] = existing_matches[0]
        self.errors.extend(record["errors"])
        return record

    def _mark_workbook_duplicates(self):
        for sheet, records in self._records.items():
            grouped = defaultdict(list)
            for record in records:
                if all(record["identity"]):
                    grouped[record["identity"]].append(record)
            for duplicates in grouped.values():
                if len(duplicates) > 1:
                    for record in duplicates:
                        error = _error(sheet, record["row"], "name", "Duplicate customer identity in workbook.")
                        record["errors"].append(error)
                        self.errors.append(error)

    def _validate_nearest_pharmacies(self):
        candidates = defaultdict(list)
        for pharmacy in Pharmacy.objects.select_related("area", "representative__user"):
            candidates[(_key(pharmacy.name), _key(pharmacy.area.name if pharmacy.area else ""))].append(pharmacy)
        for record in self._records["Pharmacies"]:
            if record["errors"]:
                continue
            target = record.get("existing") or record
            pair = (_key(record["data"].get("name")), record["area_key"])
            if target not in candidates[pair]:
                candidates[pair].append(target)

        for record in self._records["Doctors"]:
            name = record["data"].get("nearest_pharmacy_name")
            if not name:
                record["nearest_target"] = None
                continue
            area = record["data"].get("nearest_pharmacy_area")
            if area:
                matches = candidates.get((_key(name), _key(area)), [])
            else:
                matches = [candidate for (candidate_name, _), values in candidates.items() if candidate_name == _key(name) for candidate in values]
            if not matches:
                error = _error("Doctors", record["row"], "nearest_pharmacy_name", "Nearest pharmacy does not exist.")
                record["errors"].append(error)
                self.errors.append(error)
            elif len(matches) > 1:
                error = _error("Doctors", record["row"], "nearest_pharmacy_name", "Nearest pharmacy reference is ambiguous.")
                record["errors"].append(error)
                self.errors.append(error)
            else:
                record["nearest_target"] = matches[0]

    def _mark_invalid_rows(self):
        for records in self._records.values():
            for record in records:
                if record["errors"]:
                    record["status"] = "invalid"

    def _build_public_rows(self):
        for sheet, key in (("Pharmacies", "pharmacies"), ("Doctors", "doctors")):
            for record in self._records[sheet]:
                self.rows[key].append({
                    "source_row": record["row"],
                    "data": record["data"],
                    "status": record["status"],
                })

    def commit(self):
        areas_created = 0
        areas = dict(self._areas)
        for area_key, name in self._new_area_names.items():
            area = Area.objects.filter(name__iexact=name).first()
            if area is None:
                area = Area.objects.create(name=name)
                areas_created += 1
            areas[area_key] = area

        pharmacy_objects = {}
        pharmacies_created = 0
        for record in self._records["Pharmacies"]:
            if record["status"] == "existing":
                pharmacy_objects[id(record)] = record["existing"]
                continue
            data = self._serializer_data(record, areas)
            serializer = PharmacySerializer(data=data)
            serializer.is_valid(raise_exception=True)
            pharmacy_objects[id(record)] = serializer.save()
            pharmacies_created += 1

        doctors_created = 0
        for record in self._records["Doctors"]:
            if record["status"] == "existing":
                continue
            nearest = record.get("nearest_target")
            if isinstance(nearest, dict):
                nearest = pharmacy_objects[id(nearest)]
            data = self._serializer_data(record, areas)
            data["nearest_pharmacy"] = nearest.pk if nearest else None
            serializer = DoctorSerializer(data=data)
            serializer.is_valid(raise_exception=True)
            serializer.save()
            doctors_created += 1
        return {
            "success": True,
            "created": {"areas": areas_created, "pharmacies": pharmacies_created, "doctors": doctors_created},
            "skipped_existing": {
                "pharmacies": sum(r["status"] == "existing" for r in self._records["Pharmacies"]),
                "doctors": sum(r["status"] == "existing" for r in self._records["Doctors"]),
            },
        }

    @staticmethod
    def _serializer_data(record, areas):
        excluded = {"representative_username", "nearest_pharmacy_name", "nearest_pharmacy_area"}
        data = {key: value for key, value in record["data"].items() if key not in excluded}
        data["area"] = areas[record["area_key"]].pk
        data["representative"] = record["representative"].pk
        return data


def validation_error_response(upload):
    try:
        importer = CustomerWorkbookImport(upload)
        preview = importer.validate()
        return importer, preview
    except ImportFileError as exc:
        name = Path(getattr(upload, "name", "") or "").name or None
        return None, {
            "success": False,
            "can_import": False,
            "file_name": name,
            "summary": {
                "pharmacies": {"total": 0, "ready": 0, "existing": 0},
                "doctors": {"total": 0, "ready": 0, "existing": 0},
            },
            "new_areas": [],
            "rows": {"pharmacies": [], "doctors": []},
            "errors": [exc.error],
        }


def commit_customer_workbook(upload):
    """Lock, freshly validate database state, and write as one transaction."""
    with transaction.atomic():
        acquire_customer_import_lock()
        importer, preview = validation_error_response(upload)
        if not preview["can_import"]:
            return preview
        return importer.commit()
