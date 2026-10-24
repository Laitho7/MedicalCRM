from datetime import date

from django.contrib.auth.models import User
from django.urls import reverse
from rest_framework import status
from rest_framework.test import APITestCase

from .models import Area, Doctor, Manager, Pharmacy, Representative, VisitReport, VisitReportUserState
from .serializers import UserSerializer


class ReportMonitorAuthorizationTests(APITestCase):
    password = "safe-test-password"

    @classmethod
    def setUpTestData(cls):
        cls.monitor_user = User.objects.create_user("mansor.altaoil", password=cls.password)
        cls.monitor = Manager.objects.create(user=cls.monitor_user, role=Manager.ROLE_REPORT_MONITOR)
        cls.other_user = User.objects.create_user("other-reader", password=cls.password)
        cls.areas = [Area.objects.create(name=f"Area {index}", governorate=governorate) for index, governorate in enumerate(("Damascus", "Aleppo", "Homs", "Latakia", "Tartus"), 1)]
        cls.representatives = []
        for index, area in enumerate(cls.areas, 1):
            user = User.objects.create_user(f"rep-{index}", password=cls.password)
            cls.representatives.append(Representative.objects.create(user=user, area=area, governorate=area.governorate))
        cls.doctors = [Doctor.objects.create(name=f"Doctor {index}", area=area, representative=representative) for index, (area, representative) in enumerate(zip(cls.areas, cls.representatives), 1)]
        cls.pharmacies = [Pharmacy.objects.create(name=f"Pharmacy {index}", area=area, representative=representative) for index, (area, representative) in enumerate(zip(cls.areas, cls.representatives), 1)]
        cls.reports = [VisitReport.objects.create(doctor=doctor, representative=doctor.representative, visit_date=date(2026, 1, index), report=f"Report {index}") for index, doctor in enumerate(cls.doctors, 1)]

    def authenticate(self):
        self.client.force_authenticate(user=self.monitor_user)

    def test_auth_me_and_all_five_governorates_are_readable(self):
        self.authenticate()
        me = self.client.get(reverse("current-user"))
        self.assertEqual(me.status_code, status.HTTP_200_OK)
        self.assertEqual(me.data["user"]["role"], "report_monitor")
        self.assertEqual(me.data["user"]["profile_id"], self.monitor.pk)
        def items(response):
            payload = response.data
            return payload.get("results", []) if isinstance(payload, dict) else payload

        self.assertEqual(len(items(self.client.get(reverse("representative-list-create")))), 5)
        self.assertEqual(len(items(self.client.get(reverse("doctor-list-create")))), 5)
        self.assertEqual(len(items(self.client.get(reverse("pharmacy-list-create")))), 5)
        reports = self.client.get(reverse("report-list-create"), {"view": "all"})
        self.assertEqual(reports.status_code, status.HTTP_200_OK)
        self.assertEqual(len(items(reports)), 5)
        self.assertEqual(self.client.get(reverse("dashboard-summary")).status_code, status.HTTP_200_OK)

    def test_report_monitor_can_read_linked_context_and_only_changes_own_state(self):
        self.authenticate()
        doctor_context = self.client.get(reverse("doctor-detail", args=[self.doctors[0].pk]))
        self.assertEqual(doctor_context.status_code, status.HTTP_200_OK)
        relationship_context = self.client.get(reverse("doctor-relationships", args=[self.doctors[0].pk]))
        self.assertEqual(relationship_context.status_code, status.HTTP_200_OK)
        state = VisitReportUserState.objects.create(report=self.reports[0], user=self.other_user, is_bookmarked=True)
        update = self.client.patch(reverse("report-state", args=[self.reports[0].pk]), {"is_read": True, "is_bookmarked": True}, format="json")
        self.assertEqual(update.status_code, status.HTTP_200_OK)
        monitor_state = VisitReportUserState.objects.get(report=self.reports[0], user=self.monitor_user)
        self.assertTrue(monitor_state.is_read)
        self.assertTrue(monitor_state.is_bookmarked)
        state.refresh_from_db()
        self.assertFalse(state.is_read)
        self.assertTrue(state.is_bookmarked)

    def test_report_monitor_cannot_write_or_access_unrelated_operations(self):
        self.authenticate()
        writes = (
            (reverse("representative-list-create"), {"username": "new-rep"}),
            (reverse("doctor-list-create"), {"name": "New Doctor"}),
            (reverse("pharmacy-list-create"), {"name": "New Pharmacy"}),
            (reverse("report-list-create"), {"report": "No write"}),
            (reverse("area-list-create"), {"name": "New Area", "governorate": "Damascus"}),
            (reverse("manager-list-create"), {"username": "new-manager"}),
            (reverse("gift-list-create"), {"gift_type": "Gift"}),
            (reverse("customer-event-list-create"), {"title": "Event"}),
            (reverse("representative-leave-list-create"), {"representative": self.representatives[0].pk}),
        )
        for path, payload in writes:
            self.assertIn(self.client.post(path, payload, format="json").status_code, {status.HTTP_403_FORBIDDEN, status.HTTP_405_METHOD_NOT_ALLOWED}, path)
        self.assertEqual(self.client.get(reverse("notification-list")).status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(
            self.client.post(
                reverse("push-device-register"),
                {"firebase_installation_id": "monitor-device", "fcm_token": "secret"},
                format="json",
            ).status_code,
            status.HTTP_403_FORBIDDEN,
        )
        self.assertEqual(self.client.get(reverse("product-question-list-create")).status_code, status.HTTP_200_OK)
        self.assertEqual(self.client.get(reverse("product-question-list-create")).data, [])
        self.assertEqual(UserSerializer(self.monitor_user).data["role"], "report_monitor")
