from datetime import date

from django.contrib.auth.models import User
from django.test import TestCase
from rest_framework.test import APIClient

from .models import (
    Area,
    Doctor,
    DoctorProfile,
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
