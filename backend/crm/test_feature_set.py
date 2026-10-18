from datetime import date

from django.contrib.auth.models import User
from django.test import TestCase
from rest_framework.test import APIClient

from .models import (
    Area,
    Doctor,
    DoctorProfile,
    DoctorProfileRelationship,
    Manager,
    ProductManager,
    ProductQuestion,
    Representative,
    VisitReport,
)


class SharedDoctorAndProductQuestionTests(TestCase):
    def setUp(self):
        self.client = APIClient()
        self.user = User.objects.create_user("rep", password="pw")
        self.other_user = User.objects.create_user("other", password="pw")
        self.rep = Representative.objects.create(user=self.user, governorate="Damascus")
        self.other_rep = Representative.objects.create(user=self.other_user, governorate="Aleppo")
        area = Area.objects.create(name="Area", governorate="Damascus")
        self.profile = DoctorProfile.objects.create(name="Shared Doctor", specialty="Dermatology")
        self.doctor = Doctor.objects.create(name="Shared Doctor", representative=self.rep, area=area, doctor_profile=self.profile)
        self.other_doctor = Doctor.objects.create(name="Shared Doctor", representative=self.other_rep, doctor_profile=self.profile)

    def authenticate(self, user):
        self.client.force_authenticate(user=user)

    def test_representative_sees_profile_but_only_own_location(self):
        self.authenticate(self.user)
        response = self.client.get(f"/api/doctor-profiles/{self.profile.pk}/")
        self.assertEqual(response.status_code, 200)
        self.assertEqual([row["id"] for row in response.data["locations"]], [self.doctor.pk])

    def test_product_question_rejects_draft_and_scopes_inbox(self):
        draft = VisitReport.objects.create(doctor=self.doctor, representative=self.rep, visit_date=date.today(), report="draft", is_draft=True)
        pm_user = User.objects.create_user("pm", password="pw")
        pm = ProductManager.objects.create(user=pm_user)
        self.authenticate(self.user)
        rejected = self.client.post("/api/product-questions/", {"report": draft.pk, "assigned_product_manager": pm.pk, "question_text": "Question"}, format="json")
        self.assertEqual(rejected.status_code, 400)

        report = VisitReport.objects.create(doctor=self.doctor, representative=self.rep, visit_date=date.today(), report="submitted")
        created = self.client.post("/api/product-questions/", {"report": report.pk, "assigned_product_manager": pm.pk, "question_text": "Question"}, format="json")
        self.assertEqual(created.status_code, 201)
        self.assertTrue(ProductQuestion.objects.filter(report=report, status=ProductQuestion.STATUS_OPEN).exists())
        self.authenticate(pm_user)
        inbox = self.client.get("/api/product-questions/")
        self.assertEqual(inbox.status_code, 200)
        self.assertEqual(len(inbox.data), 1)
        answered = self.client.patch(f"/api/product-questions/{created.data['id']}/", {"answer_text": "Answer"}, format="json")
        self.assertEqual(answered.status_code, 200)

    def test_product_manager_cannot_change_linked_report(self):
        pm_user = User.objects.create_user("pm2", password="pw")
        pm = ProductManager.objects.create(user=pm_user)
        report = VisitReport.objects.create(doctor=self.doctor, representative=self.rep, visit_date=date.today(), report="submitted")
        question = ProductQuestion.objects.create(report=report, asking_representative=self.rep, assigned_product_manager=pm, question_text="Question")
        self.authenticate(pm_user)
        response = self.client.patch(f"/api/product-questions/{question.pk}/", {"answer_text": "Answer", "report": self.other_doctor.pk}, format="json")
        self.assertEqual(response.status_code, 400)

    def test_product_manager_login_auth_me_and_operational_access_boundaries(self):
        pm_user = User.objects.create_user("reham.halloum", password="pm-password")
        pm = ProductManager.objects.create(user=pm_user, is_active=True)
        report = VisitReport.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            visit_date=date.today(),
            report="Submitted report",
        )
        question = ProductQuestion.objects.create(
            report=report,
            asking_representative=self.rep,
            assigned_product_manager=pm,
            question_text="What should we recommend?",
        )

        login = self.client.post(
            "/api/auth/login/",
            {"username": "reham.halloum", "password": "pm-password"},
            format="json",
        )
        self.assertEqual(login.status_code, 200)
        self.assertEqual(login.data["user"]["role"], "product_manager")
        self.assertEqual(login.data["user"]["profile_id"], pm.pk)

        self.client.force_authenticate(user=pm_user)
        auth_me = self.client.get("/api/auth/me/")
        self.assertEqual(auth_me.status_code, 200)
        self.assertEqual(auth_me.data["user"]["role"], "product_manager")

        for path in (
            "/api/doctors/",
            "/api/pharmacies/",
            "/api/reports/",
            "/api/gifts/",
            "/api/events/",
            "/api/dashboard/",
        ):
            self.assertEqual(self.client.get(path).status_code, 403, path)

        inbox = self.client.get("/api/product-questions/")
        self.assertEqual(inbox.status_code, 200)
        self.assertEqual([item["id"] for item in inbox.data], [question.pk])
        answered = self.client.patch(
            f"/api/product-questions/{question.pk}/",
            {"answer_text": "Use the approved product guidance."},
            format="json",
        )
        self.assertEqual(answered.status_code, 200)

    def test_representative_can_link_owned_standalone_location_without_merging_history(self):
        standalone = Doctor.objects.create(
            name="Standalone Doctor",
            representative=self.rep,
            clinic_hours="Sunday 09:00-13:00",
            location_notes="Second floor",
        )
        report = VisitReport.objects.create(
            doctor=standalone,
            representative=self.rep,
            visit_date=date.today(),
            report="Existing location report",
        )

        self.authenticate(self.user)
        response = self.client.patch(
            f"/api/doctors/{standalone.pk}/",
            {"doctor_profile": self.profile.pk},
            format="json",
        )

        self.assertEqual(response.status_code, 200)
        standalone.refresh_from_db()
        self.assertEqual(standalone.doctor_profile_id, self.profile.pk)
        self.assertEqual(standalone.representative_id, self.rep.pk)
        self.assertEqual(standalone.clinic_hours, "Sunday 09:00-13:00")
        self.assertEqual(standalone.location_notes, "Second floor")
        self.assertTrue(VisitReport.objects.filter(pk=report.pk, doctor=standalone).exists())

    def test_representative_cannot_link_another_representatives_location(self):
        standalone = Doctor.objects.create(name="Other Doctor", representative=self.other_rep)
        self.authenticate(self.user)

        response = self.client.patch(
            f"/api/doctors/{standalone.pk}/",
            {"doctor_profile": self.profile.pk},
            format="json",
        )

        self.assertEqual(response.status_code, 404)

    def test_relationship_update_inverse_display_and_duplicate_scope(self):
        other_profile = DoctorProfile.objects.create(name="Related Doctor")
        relationship = DoctorProfileRelationship.objects.create(
            profile=self.profile,
            related_profile=other_profile,
            relation_type="parent",
            note="Original note",
        )

        self.authenticate(self.user)
        inverse_response = self.client.get(f"/api/doctor-profiles/{other_profile.pk}/")
        self.assertEqual(inverse_response.status_code, 200)
        inverse = inverse_response.data["relationships"][0]
        self.assertTrue(inverse["inverse"])
        self.assertEqual(inverse["relation_type"], "child")

        denied = self.client.patch(
            f"/api/doctor-profile-relationships/{relationship.pk}/",
            {"relation_type": "spouse", "note": "Denied"},
            format="json",
        )
        self.assertEqual(denied.status_code, 403)

        gm = User.objects.create_superuser("relationship-gm", password="pw", email="gm@example.com")
        self.authenticate(gm)
        updated = self.client.patch(
            f"/api/doctor-profile-relationships/{relationship.pk}/",
            {"relation_type": "spouse", "note": "Updated note"},
            format="json",
        )
        self.assertEqual(updated.status_code, 200)
        relationship.refresh_from_db()
        self.assertEqual(relationship.relation_type, "spouse")
        self.assertEqual(relationship.note, "Updated note")

        duplicate = self.client.post(
            "/api/doctor-profile-relationships/",
            {
                "profile": other_profile.pk,
                "related_profile": self.profile.pk,
                "relation_type": "sibling",
            },
            format="json",
        )
        self.assertEqual(duplicate.status_code, 400)

    def test_direct_doctor_relationship_atomically_profiles_locations_and_preserves_history(self):
        standalone = Doctor.objects.create(
            name="Standalone Doctor",
            specialty="Cardiology",
            phone="0100",
            representative=self.rep,
            clinic_hours="Monday 09:00-12:00",
            location_notes="Front desk",
        )
        related = Doctor.objects.create(
            name="Related Doctor",
            specialty="Neurology",
            representative=self.rep,
        )
        report = VisitReport.objects.create(
            doctor=standalone,
            representative=self.rep,
            visit_date=date.today(),
            report="Keep this report",
        )
        gm = User.objects.create_superuser("direct-relationship-gm", password="pw", email="direct@example.com")
        self.authenticate(gm)

        response = self.client.post(
            f"/api/doctors/{standalone.pk}/relationships/",
            {
                "related_doctor": related.pk,
                "relation_type": "professional_referral",
                "note": "Refer patients when appropriate",
            },
            format="json",
        )

        self.assertEqual(response.status_code, 201)
        standalone.refresh_from_db()
        related.refresh_from_db()
        self.assertIsNotNone(standalone.doctor_profile_id)
        self.assertIsNotNone(related.doctor_profile_id)
        self.assertEqual(standalone.representative_id, self.rep.pk)
        self.assertEqual(standalone.clinic_hours, "Monday 09:00-12:00")
        self.assertEqual(standalone.location_notes, "Front desk")
        self.assertTrue(VisitReport.objects.filter(pk=report.pk, doctor=standalone).exists())
        relationship = DoctorProfileRelationship.objects.get(
            profile=standalone.doctor_profile,
            related_profile=related.doctor_profile,
        )
        self.assertEqual(relationship.note, "Refer patients when appropriate")

        duplicate = self.client.post(
            f"/api/doctors/{standalone.pk}/relationships/",
            {"related_doctor": related.pk, "relation_type": "other"},
            format="json",
        )
        self.assertEqual(duplicate.status_code, 400)

    def test_direct_doctor_relationship_requires_gm_and_scopes_locations(self):
        related = Doctor.objects.create(name="Other Representative Doctor", representative=self.other_rep)
        self.authenticate(self.user)

        denied = self.client.post(
            f"/api/doctors/{self.doctor.pk}/relationships/",
            {"related_doctor": related.pk, "relation_type": "sibling"},
            format="json",
        )
        self.assertEqual(denied.status_code, 403)
        self.assertEqual(DoctorProfile.objects.filter(name="Other Representative Doctor").count(), 0)
