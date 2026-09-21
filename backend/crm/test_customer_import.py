from io import BytesIO
from concurrent.futures import ThreadPoolExecutor
from unittest import skipUnless
from unittest.mock import MagicMock, patch
from zipfile import ZIP_DEFLATED, ZipFile

from django.contrib.auth.models import User
from django.core.files.uploadedfile import SimpleUploadedFile
from django.db import connection
from django.test import TransactionTestCase
from django.urls import reverse
from openpyxl import Workbook
from rest_framework import status
from rest_framework.test import APITestCase

from .models import Area, Doctor, Manager, Pharmacy, Representative, CUSTOMER_PHONE_MAX_LENGTH
from .customer_import import (
    CUSTOMER_IMPORT_ADVISORY_LOCK_KEY,
    acquire_customer_import_lock,
    commit_customer_workbook,
)


PHARMACY_HEADERS = [
    "name", "pharmacist_name", "phone", "rating", "area", "address",
    "representative_username", "is_supportive",
    "interested_in_social_media", "not_supportive_reason",
]
DOCTOR_HEADERS = [
    "name", "specialty", "phone", "rating", "area", "address",
    "representative_username", "nearest_pharmacy_name",
    "nearest_pharmacy_area", "is_supportive",
    "interested_in_social_media", "not_supportive_reason",
]


class CustomerImportTests(APITestCase):
    @classmethod
    def setUpTestData(cls):
        cls.gm_user = User.objects.create_user("gm")
        Manager.objects.create(user=cls.gm_user, role=Manager.ROLE_GENERAL_MANAGER)
        cls.manager_user = User.objects.create_user("manager")
        cls.manager = Manager.objects.create(user=cls.manager_user)
        cls.rep_user = User.objects.create_user("RepOne")
        cls.rep = Representative.objects.create(user=cls.rep_user, manager=cls.manager)

    def upload(self, pharmacies=None, doctors=None, pharmacy_headers=None,
               doctor_headers=None, sheets=("Pharmacies", "Doctors"), name="customers.xlsx"):
        workbook = Workbook()
        workbook.remove(workbook.active)
        for sheet in sheets:
            worksheet = workbook.create_sheet(sheet)
            if sheet.strip().casefold() == "pharmacies":
                worksheet.append(pharmacy_headers or PHARMACY_HEADERS)
                for row in pharmacies or []:
                    worksheet.append(row)
            elif sheet.strip().casefold() == "doctors":
                worksheet.append(doctor_headers or DOCTOR_HEADERS)
                for row in doctors or []:
                    worksheet.append(row)
        stream = BytesIO()
        workbook.save(stream)
        return SimpleUploadedFile(name, stream.getvalue(), content_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")

    def valid_rows(self, area="New Area"):
        pharmacy = ["Good Pharmacy", "Pat", "123", "A", area, "Street", "repone", True, False, None]
        doctor = ["Good Doctor", "Cardiology", "456", "B", area, "Clinic", "REPONE", "Good Pharmacy", area.lower(), True, True, None]
        return pharmacy, doctor

    def post(self, endpoint, upload=None, user=None):
        self.client.force_authenticate(user=user or self.gm_user)
        data = {} if upload is None else {"file": upload}
        return self.client.post(reverse(endpoint), data, format="multipart")

    def test_only_general_manager_can_preview_and_commit(self):
        for endpoint in ("customer-import-preview", "customer-import-commit"):
            self.client.force_authenticate(user=None)
            self.assertEqual(self.client.post(reverse(endpoint), {}, format="multipart").status_code, status.HTTP_401_UNAUTHORIZED)
        for endpoint in ("customer-import-preview", "customer-import-commit"):
            self.assertEqual(self.post(endpoint, self.upload(), self.manager_user).status_code, status.HTTP_403_FORBIDDEN)
            self.assertEqual(self.post(endpoint, self.upload(), self.rep_user).status_code, status.HTTP_403_FORBIDDEN)
            self.assertNotEqual(self.post(endpoint, self.upload(), self.gm_user).status_code, status.HTTP_403_FORBIDDEN)

    def test_missing_file_wrong_extension_empty_and_corrupt_file(self):
        self.assertEqual(self.post("customer-import-preview").status_code, 400)
        self.assertEqual(self.post("customer-import-preview", self.upload(name="bad.xls")).status_code, 400)
        self.assertEqual(self.post("customer-import-preview", SimpleUploadedFile("empty.xlsx", b"")).status_code, 400)
        response = self.post("customer-import-preview", SimpleUploadedFile("bad.xlsx", b"not a zip"))
        self.assertEqual(response.status_code, 400)
        self.assertIn("valid .xlsx", response.data["errors"][0]["message"])

    def test_compressed_and_expanded_size_limits(self):
        too_large = SimpleUploadedFile("large.xlsx", b"x" * (10 * 1024 * 1024 + 1))
        response = self.post("customer-import-preview", too_large)
        self.assertEqual(response.status_code, 400)
        self.assertIn("10 MB", response.data["errors"][0]["message"])

        stream = BytesIO()
        with ZipFile(stream, "w", ZIP_DEFLATED) as archive:
            archive.writestr("large.xml", b"0" * (50 * 1024 * 1024 + 1))
        expanded = self.post("customer-import-preview", SimpleUploadedFile("expanded.xlsx", stream.getvalue()))
        self.assertEqual(expanded.status_code, 400)
        self.assertIn("expanded workbook", expanded.data["errors"][0]["message"])

    def test_corrupt_xml_returns_structured_error(self):
        valid = self.upload()
        source = BytesIO(valid.read())
        output = BytesIO()
        with ZipFile(source) as original, ZipFile(output, "w", ZIP_DEFLATED) as corrupt:
            for member in original.infolist():
                content = original.read(member.filename)
                if member.filename == "xl/workbook.xml":
                    content = b"<workbook><broken>"
                corrupt.writestr(member, content)
        response = self.post("customer-import-preview", SimpleUploadedFile("corrupt.xlsx", output.getvalue()))
        self.assertEqual(response.status_code, 400)
        self.assertEqual(set(response.data["errors"][0]), {"sheet", "row", "column", "message"})

    def test_missing_sheet_and_missing_or_duplicate_headers(self):
        missing_sheet = self.post("customer-import-preview", self.upload(sheets=("Pharmacies",)))
        self.assertEqual(missing_sheet.status_code, 400)
        self.assertEqual(missing_sheet.data["errors"][0]["sheet"], "Doctors")
        missing_header = self.post("customer-import-preview", self.upload(pharmacy_headers=["name", "area"]))
        self.assertEqual(missing_header.status_code, 400)
        duplicate = self.post("customer-import-preview", self.upload(pharmacy_headers=PHARMACY_HEADERS + [" NAME "]))
        self.assertEqual(duplicate.status_code, 400)
        self.assertTrue(any(error["message"] == "Duplicate header name." for error in duplicate.data["errors"]))

    def test_extra_and_duplicate_normalized_worksheets_are_rejected(self):
        extra = self.post("customer-import-preview", self.upload(sheets=("Pharmacies", "Doctors", "Notes")))
        self.assertEqual(extra.status_code, 400)
        self.assertTrue(any("Unexpected worksheet" in error["message"] for error in extra.data["errors"]))
        duplicate = self.post("customer-import-preview", self.upload(sheets=("Pharmacies", " Pharmacies ", "Doctors")))
        self.assertEqual(duplicate.status_code, 400)
        self.assertTrue(any("Duplicate normalized worksheet" in error["message"] for error in duplicate.data["errors"]))
        wrong_case = self.post("customer-import-preview", self.upload(sheets=("Pharmacies", "doctors")))
        self.assertEqual(wrong_case.status_code, 400)
        self.assertTrue(any("Unexpected worksheet" in error["message"] for error in wrong_case.data["errors"]))

    def test_valid_preview_has_stable_shape_and_zero_writes(self):
        pharmacy, doctor = self.valid_rows()
        before = (Area.objects.count(), Pharmacy.objects.count(), Doctor.objects.count())
        response = self.post("customer-import-preview", self.upload([pharmacy], [doctor], sheets=(" Pharmacies ", "Doctors")))
        self.assertEqual(response.status_code, 200)
        self.assertEqual(set(response.data), {"success", "can_import", "file_name", "summary", "new_areas", "rows", "errors"})
        self.assertEqual(response.data["summary"]["pharmacies"], {"total": 1, "ready": 1, "existing": 0})
        self.assertEqual(response.data["rows"]["doctors"][0]["source_row"], 2)
        self.assertEqual(response.data["rows"]["doctors"][0]["status"], "ready")
        self.assertEqual((Area.objects.count(), Pharmacy.objects.count(), Doctor.objects.count()), before)

    def test_customer_phone_at_bound_is_preserved_and_over_bound_is_rejected(self):
        phone = "9" * CUSTOMER_PHONE_MAX_LENGTH
        pharmacy, doctor = self.valid_rows()
        pharmacy[2] = phone
        doctor[2] = phone
        response = self.post("customer-import-preview", self.upload([pharmacy], [doctor]))
        self.assertTrue(response.data["can_import"])
        self.assertEqual(response.data["errors"], [])

        pharmacy[0] = "Too Long Pharmacy"
        pharmacy[2] = "9" * (CUSTOMER_PHONE_MAX_LENGTH + 1)
        response = self.post("customer-import-preview", self.upload([pharmacy]))
        self.assertFalse(response.data["can_import"])
        self.assertTrue(any(error["column"] == "phone" for error in response.data["errors"]))

    def test_customer_phone_is_preserved_exactly_on_commit(self):
        phone = "+963 11 123456 ext. 123456789012345678901234"
        self.assertLessEqual(len(phone), CUSTOMER_PHONE_MAX_LENGTH)
        pharmacy, _ = self.valid_rows()
        pharmacy[0] = "Exact Phone Pharmacy"
        pharmacy[2] = phone
        response = self.post("customer-import-commit", self.upload([pharmacy]))
        self.assertEqual(response.status_code, 201)
        self.assertEqual(Pharmacy.objects.get(name=pharmacy[0]).phone, phone)

    def test_omitted_support_columns_preview_as_not_specified(self):
        pharmacy = ["Unspecified Pharmacy", "Pat", "123", "A", "New Area", "Street", "repone"]
        doctor = ["Unspecified Doctor", "Cardiology", "456", "B", "New Area", "Clinic", "REPONE", None, None]
        pharmacy_headers = ["name", "pharmacist_name", "phone", "rating", "area", "address", "representative_username"]
        doctor_headers = ["name", "specialty", "phone", "rating", "area", "address", "representative_username", "nearest_pharmacy_name", "nearest_pharmacy_area"]
        before = (Area.objects.count(), Pharmacy.objects.count(), Doctor.objects.count())

        response = self.post(
            "customer-import-preview",
            self.upload(
                [pharmacy],
                [doctor],
                pharmacy_headers=pharmacy_headers,
                doctor_headers=doctor_headers,
            ),
        )

        self.assertEqual(response.status_code, 200)
        self.assertTrue(response.data["can_import"])
        self.assertEqual(response.data["summary"]["pharmacies"]["ready"], 1)
        self.assertEqual(response.data["summary"]["doctors"]["ready"], 1)
        self.assertEqual(response.data["errors"], [])
        self.assertEqual((Area.objects.count(), Pharmacy.objects.count(), Doctor.objects.count()), before)

    def test_omitted_support_columns_commit_as_null(self):
        pharmacy = ["Unspecified Pharmacy", "Pat", "123", "A", "New Area", "Street", "repone"]
        doctor = ["Unspecified Doctor", "Cardiology", "456", "B", "New Area", "Clinic", "REPONE", "Unspecified Pharmacy", "New Area"]
        pharmacy_headers = ["name", "pharmacist_name", "phone", "rating", "area", "address", "representative_username"]
        doctor_headers = ["name", "specialty", "phone", "rating", "area", "address", "representative_username", "nearest_pharmacy_name", "nearest_pharmacy_area"]

        response = self.post(
            "customer-import-commit",
            self.upload(
                [pharmacy],
                [doctor],
                pharmacy_headers=pharmacy_headers,
                doctor_headers=doctor_headers,
            ),
        )

        self.assertEqual(response.status_code, 201)
        self.assertIsNone(Pharmacy.objects.get(name="Unspecified Pharmacy").is_supportive)
        self.assertIsNone(Doctor.objects.get(name="Unspecified Doctor").is_supportive)

    def test_valid_commit_creates_area_pharmacy_then_linked_doctor(self):
        pharmacy, doctor = self.valid_rows()
        response = self.post("customer-import-commit", self.upload([pharmacy], [doctor]))
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.data["created"], {"areas": 1, "pharmacies": 1, "doctors": 1})
        pharmacy_obj = Pharmacy.objects.get(name="Good Pharmacy")
        self.assertEqual(Doctor.objects.get(name="Good Doctor").nearest_pharmacy, pharmacy_obj)

    def test_existing_area_is_reused_case_insensitively(self):
        existing = Area.objects.create(name="Mixed Case")
        pharmacy, doctor = self.valid_rows(" mixed case ")
        response = self.post("customer-import-commit", self.upload([pharmacy], [doctor]))
        self.assertEqual(response.data["created"]["areas"], 0)
        self.assertEqual(Pharmacy.objects.get(name="Good Pharmacy").area, existing)

    def test_unknown_and_inactive_representatives_are_rejected(self):
        pharmacy, _ = self.valid_rows()
        pharmacy[6] = "missing"
        unknown = self.post("customer-import-preview", self.upload([pharmacy]))
        self.assertTrue(any("does not exist" in e["message"] for e in unknown.data["errors"]))
        self.rep.is_active = False
        self.rep.save(update_fields=["is_active"])
        pharmacy[6] = "RepOne"
        inactive_profile = self.post("customer-import-preview", self.upload([pharmacy]))
        self.assertTrue(any("profile is inactive" in e["message"] for e in inactive_profile.data["errors"]))
        self.rep.is_active = True
        self.rep.save(update_fields=["is_active"])
        self.rep_user.is_active = False
        self.rep_user.save(update_fields=["is_active"])
        inactive_user = self.post("customer-import-preview", self.upload([pharmacy]))
        self.assertTrue(any("user is inactive" in e["message"] for e in inactive_user.data["errors"]))

    def test_ambiguous_case_insensitive_representative_is_rejected(self):
        other_user = User.objects.create_user("rEpOnE")
        Representative.objects.create(user=other_user, manager=self.manager)
        pharmacy, _ = self.valid_rows()
        response = self.post("customer-import-preview", self.upload([pharmacy]))
        self.assertEqual(response.status_code, 400)
        self.assertTrue(any("username is ambiguous" in error["message"] for error in response.data["errors"]))

    def test_ambiguous_existing_areas_are_rejected(self):
        Area.objects.create(name="North")
        Area.objects.create(name="north")
        pharmacy, _ = self.valid_rows("NORTH")
        response = self.post("customer-import-preview", self.upload([pharmacy]))
        self.assertEqual(response.status_code, 400)
        self.assertTrue(any(error["column"] == "area" and "ambiguous" in error["message"] for error in response.data["errors"]))

    def test_invalid_rating_boolean_and_supportive_rule(self):
        pharmacy, _ = self.valid_rows()
        pharmacy[3] = "D"
        rating = self.post("customer-import-preview", self.upload([pharmacy]))
        self.assertTrue(any(e["column"] == "rating" for e in rating.data["errors"]))
        pharmacy[3], pharmacy[7] = "B", "perhaps"
        boolean = self.post("customer-import-preview", self.upload([pharmacy]))
        self.assertTrue(any(e["column"] == "is_supportive" for e in boolean.data["errors"]))
        pharmacy[7], pharmacy[9] = False, None
        reason = self.post("customer-import-preview", self.upload([pharmacy]))
        self.assertTrue(any(e["column"] == "not_supportive_reason" for e in reason.data["errors"]))

    def test_duplicate_customer_identity_in_workbook_is_error(self):
        pharmacy, _ = self.valid_rows()
        duplicate = list(pharmacy)
        duplicate[0], duplicate[4], duplicate[6] = " good pharmacy ", "NEW AREA", "REPONE"
        response = self.post("customer-import-preview", self.upload([pharmacy, duplicate]))
        self.assertEqual(response.status_code, 400)
        self.assertEqual(sum("Duplicate customer" in e["message"] for e in response.data["errors"]), 2)

    def test_existing_identity_is_skipped_and_not_overwritten(self):
        area = Area.objects.create(name="New Area")
        existing = Pharmacy.objects.create(name="Good Pharmacy", area=area, representative=self.rep, rating="C", is_supportive=True)
        pharmacy, _ = self.valid_rows()
        response = self.post("customer-import-commit", self.upload([pharmacy]))
        self.assertEqual(response.data["created"]["pharmacies"], 0)
        self.assertEqual(response.data["skipped_existing"]["pharmacies"], 1)
        existing.refresh_from_db()
        self.assertEqual(existing.rating, "C")

    def test_ambiguous_and_missing_nearest_pharmacy_are_errors(self):
        first = Area.objects.create(name="First")
        second = Area.objects.create(name="Second")
        Pharmacy.objects.create(name="Shared", area=first, representative=self.rep, is_supportive=True)
        Pharmacy.objects.create(name="Shared", area=second, representative=self.rep, is_supportive=True)
        _, doctor = self.valid_rows()
        doctor[7], doctor[8] = "Shared", None
        ambiguous = self.post("customer-import-preview", self.upload(doctors=[doctor]))
        self.assertTrue(any("ambiguous" in e["message"] for e in ambiguous.data["errors"]))
        doctor[7] = "Absent"
        missing = self.post("customer-import-preview", self.upload(doctors=[doctor]))
        self.assertTrue(any("does not exist" in e["message"] for e in missing.data["errors"]))

    def test_name_and_area_nearest_pharmacy_ambiguity_is_rejected(self):
        area = Area.objects.create(name="Shared Area")
        other_user = User.objects.create_user("OtherRep")
        other_rep = Representative.objects.create(user=other_user, manager=self.manager)
        Pharmacy.objects.create(name="Shared", area=area, representative=self.rep, is_supportive=True)
        Pharmacy.objects.create(name="Shared", area=area, representative=other_rep, is_supportive=True)
        _, doctor = self.valid_rows("Shared Area")
        doctor[7], doctor[8] = "Shared", "shared area"
        response = self.post("customer-import-preview", self.upload(doctors=[doctor]))
        self.assertEqual(response.status_code, 400)
        self.assertTrue(any("ambiguous" in error["message"] for error in response.data["errors"]))

    def test_existing_workbook_pharmacy_and_db_pharmacy_references_resolve(self):
        area = Area.objects.create(name="Existing Area")
        existing = Pharmacy.objects.create(name="Existing Pharmacy", area=area, representative=self.rep, rating="C", is_supportive=True)
        workbook_pharmacy = ["Existing Pharmacy", None, None, "A", "existing area", None, "RepOne", True, False, None]
        doctor = ["Workbook Link", None, None, "B", "Existing Area", None, "RepOne", "Existing Pharmacy", "EXISTING AREA", True, False, None]
        response = self.post("customer-import-commit", self.upload([workbook_pharmacy], [doctor]))
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.data["skipped_existing"]["pharmacies"], 1)
        self.assertEqual(Doctor.objects.get(name="Workbook Link").nearest_pharmacy, existing)

        db_doctor = ["DB Link", None, None, "B", "Existing Area", None, "RepOne", "Existing Pharmacy", None, True, False, None]
        db_response = self.post("customer-import-commit", self.upload(doctors=[db_doctor]))
        self.assertEqual(db_response.status_code, 201)
        self.assertEqual(Doctor.objects.get(name="DB Link").nearest_pharmacy, existing)

    def test_trailing_empty_rows_are_ignored_and_formula_is_invalid(self):
        pharmacy, _ = self.valid_rows()
        workbook = self.upload([pharmacy])
        response = self.post("customer-import-preview", workbook)
        self.assertEqual(response.data["summary"]["pharmacies"]["total"], 1)

        formula_row = list(pharmacy)
        formula_row[2] = "=1+1"
        formula = self.post("customer-import-preview", self.upload([formula_row]))
        self.assertEqual(formula.status_code, 400)
        matching = [error for error in formula.data["errors"] if error["message"] == "Formula cells are not allowed."]
        self.assertEqual(matching[0]["column"], "phone")
        self.assertEqual(formula.data["rows"]["pharmacies"][0]["status"], "invalid")

    def test_data_row_limit_is_enforced(self):
        pharmacy, _ = self.valid_rows()
        second = list(pharmacy)
        second[0] = "Second Pharmacy"
        with patch("crm.customer_import.MAX_DATA_ROWS_PER_SHEET", 1):
            response = self.post("customer-import-preview", self.upload([pharmacy, second]))
        self.assertEqual(response.status_code, 400)
        self.assertTrue(any("data-row limit" in error["message"] for error in response.data["errors"]))

    def test_invalid_commit_is_atomic_and_creates_nothing(self):
        pharmacy, doctor = self.valid_rows("Atomic Area")
        doctor[3] = "invalid"
        before = (Area.objects.count(), Pharmacy.objects.count(), Doctor.objects.count())
        response = self.post("customer-import-commit", self.upload([pharmacy], [doctor]))
        self.assertEqual(response.status_code, 400)
        self.assertEqual((Area.objects.count(), Pharmacy.objects.count(), Doctor.objects.count()), before)

    def test_commit_exception_after_area_creation_rolls_back_everything(self):
        pharmacy, doctor = self.valid_rows("Rollback Area")
        upload = self.upload([pharmacy], [doctor])
        with patch("crm.customer_import.PharmacySerializer.save", side_effect=RuntimeError("controlled failure")):
            with self.assertRaisesRegex(RuntimeError, "controlled failure"):
                commit_customer_workbook(upload)
        self.assertFalse(Area.objects.filter(name="Rollback Area").exists())
        self.assertFalse(Pharmacy.objects.filter(name="Good Pharmacy").exists())
        self.assertFalse(Doctor.objects.filter(name="Good Doctor").exists())

    def test_reimport_does_not_duplicate_customers(self):
        pharmacy, doctor = self.valid_rows()
        first = self.post("customer-import-commit", self.upload([pharmacy], [doctor]))
        second = self.post("customer-import-commit", self.upload([pharmacy], [doctor]))
        self.assertEqual(first.status_code, 201)
        self.assertEqual(second.data["created"], {"areas": 0, "pharmacies": 0, "doctors": 0})
        self.assertEqual(second.data["skipped_existing"], {"pharmacies": 1, "doctors": 1})
        self.assertEqual(Pharmacy.objects.filter(name="Good Pharmacy").count(), 1)
        self.assertEqual(Doctor.objects.filter(name="Good Doctor").count(), 1)

    def test_commit_locks_before_fresh_validation_and_write(self):
        events = []
        importer = MagicMock()
        importer.commit.side_effect = lambda: events.append("write") or {"success": True}
        with patch("crm.customer_import.acquire_customer_import_lock", side_effect=lambda: events.append("lock")):
            with patch("crm.customer_import.validation_error_response", side_effect=lambda upload: events.append("validate") or (importer, {"can_import": True})):
                commit_customer_workbook(None)
        self.assertEqual(events, ["lock", "validate", "write"])

    def test_postgresql_lock_helper_uses_stable_transaction_lock(self):
        fake_connection = MagicMock(in_atomic_block=True, vendor="postgresql")
        cursor = fake_connection.cursor.return_value.__enter__.return_value
        with patch("crm.customer_import.connection", fake_connection):
            acquire_customer_import_lock()
        cursor.execute.assert_called_once_with(
            "SELECT pg_advisory_xact_lock(%s)",
            [CUSTOMER_IMPORT_ADVISORY_LOCK_KEY],
        )


@skipUnless(connection.vendor == "postgresql", "PostgreSQL advisory-lock concurrency test")
class PostgreSQLCustomerImportConcurrencyTests(TransactionTestCase):
    reset_sequences = True

    def setUp(self):
        gm_user = User.objects.create_user("pg-gm")
        Manager.objects.create(user=gm_user, role=Manager.ROLE_GENERAL_MANAGER)
        manager_user = User.objects.create_user("pg-manager")
        manager = Manager.objects.create(user=manager_user)
        rep_user = User.objects.create_user("pg-rep")
        Representative.objects.create(user=rep_user, manager=manager)

    @staticmethod
    def workbook():
        workbook = Workbook()
        pharmacies = workbook.active
        pharmacies.title = "Pharmacies"
        pharmacies.append(PHARMACY_HEADERS)
        pharmacies.append(["Concurrent Pharmacy", None, None, "B", "Concurrent Area", None, "pg-rep", True, False, None])
        doctors = workbook.create_sheet("Doctors")
        doctors.append(DOCTOR_HEADERS)
        doctors.append(["Concurrent Doctor", None, None, "B", "Concurrent Area", None, "pg-rep", "Concurrent Pharmacy", None, True, False, None])
        stream = BytesIO()
        workbook.save(stream)
        return SimpleUploadedFile("concurrent.xlsx", stream.getvalue())

    def test_simultaneous_commits_serialize_and_revalidate(self):
        with ThreadPoolExecutor(max_workers=2) as executor:
            results = list(executor.map(lambda _: commit_customer_workbook(self.workbook()), range(2)))
        self.assertEqual(sum(result["created"]["areas"] for result in results), 1)
        self.assertEqual(sum(result["created"]["pharmacies"] for result in results), 1)
        self.assertEqual(sum(result["created"]["doctors"] for result in results), 1)
        self.assertEqual(Area.objects.filter(name__iexact="Concurrent Area").count(), 1)
        self.assertEqual(Pharmacy.objects.filter(name__iexact="Concurrent Pharmacy").count(), 1)
        self.assertEqual(Doctor.objects.filter(name__iexact="Concurrent Doctor").count(), 1)
