from django.urls import reverse
from django.db import connection
from django.test.utils import CaptureQueriesContext
from rest_framework import status

from .models import Doctor, Pharmacy
from .tests import CRMAPITestCase


class CustomerClassificationOrderingTests(CRMAPITestCase):
    def setUp(self):
        self.authenticate(self.general_user)
        self.fixtures = []
        values = [
            ("Aplus Zeta", "A+", self.other_rep, self.other_area),
            ("A Alpha", "A", self.rep, self.area),
            ("B Bravo", "B", self.other_rep, self.other_area),
            ("Aplus Alpha", "A+", self.rep, self.area),
            ("C Charlie", "C", self.rep, self.area),
            ("Unrated Delta", "", self.other_rep, self.other_area),
        ]
        for name, rating, representative, area in values:
            self.fixtures.append(
                Doctor.objects.create(
                    name=f"GlobalSort {name}",
                    rating=rating,
                    representative=representative,
                    area=area,
                )
            )

    def _ids(self, endpoint, **params):
        response = self.client.get(
            reverse(endpoint), {
                **params,
                "search": "GlobalSort",
                "ordering": "rating",
                "page_size": 2,
            }
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        return response

    def test_doctor_classification_is_global_and_stable_across_pages(self):
        pages = [self._ids("doctor-list-create", page=page) for page in (1, 2, 3)]
        names = [row["name"] for page in pages for row in page.data["results"]]
        self.assertEqual(names, [
            "GlobalSort Aplus Alpha",
            "GlobalSort Aplus Zeta",
            "GlobalSort A Alpha",
            "GlobalSort B Bravo",
            "GlobalSort C Charlie",
            "GlobalSort Unrated Delta",
        ])
        self.assertEqual([page.data["count"] for page in pages], [6, 6, 6])

    def test_combined_search_classification_representative_and_area_filters(self):
        Doctor.objects.create(
            name="GlobalSort A Other",
            rating="A",
            representative=self.other_rep,
            area=self.other_area,
        )
        first = self.client.get(
            reverse("doctor-list-create"),
            {
                "search": "GlobalSort",
                "classification": "A+,A",
                "representative": self.other_rep.pk,
                "area": self.other_area.pk,
                "ordering": "rating",
                "page": 1,
                "page_size": 1,
            },
        )
        second = self.client.get(
            reverse("doctor-list-create"),
            {
                "search": "GlobalSort",
                "classification": "A+,A",
                "representative": self.other_rep.pk,
                "area": self.other_area.pk,
                "ordering": "rating",
                "page": 2,
                "page_size": 1,
            },
        )
        self.assertEqual(first.data["count"], 2)
        self.assertEqual(first.data["results"][0]["name"], "GlobalSort Aplus Zeta")
        self.assertEqual(second.data["results"][0]["name"], "GlobalSort A Other")

    def test_explicit_classification_order_beats_search_relevance(self):
        Doctor.objects.create(
            name="Rama",
            rating="A",
            representative=self.rep,
            area=self.area,
        )
        Doctor.objects.create(
            name="Rama Alpha",
            rating="A+",
            representative=self.other_rep,
            area=self.other_area,
        )
        response = self.client.get(
            reverse("doctor-list-create"),
            {"search": "Rama", "ordering": "rating", "page": 1},
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual([row["name"] for row in response.data["results"]], [
            "Rama Alpha", "Rama"
        ])

    def test_pharmacy_uses_the_same_global_order_and_reverse_order(self):
        values = [
            ("GlobalSort Pharmacy Aplus", "A+"),
            ("GlobalSort Pharmacy A", "A"),
            ("GlobalSort Pharmacy B", "B"),
            ("GlobalSort Pharmacy C", "C"),
            ("GlobalSort Pharmacy Unrated", ""),
        ]
        for name, rating in values:
            Pharmacy.objects.create(
                name=name,
                rating=rating,
                representative=self.other_rep,
                area=self.other_area,
            )
        response = self.client.get(
            reverse("pharmacy-list-create"),
            {"search": "GlobalSort Pharmacy", "ordering": "-rating", "page": 1},
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual([row["name"] for row in response.data["results"]], [
            "GlobalSort Pharmacy Unrated",
            "GlobalSort Pharmacy C",
            "GlobalSort Pharmacy B",
            "GlobalSort Pharmacy A",
            "GlobalSort Pharmacy Aplus",
        ])


class ReciprocalCustomerRelationshipTests(CRMAPITestCase):
    def test_pharmacy_returns_all_linked_doctors_and_updates_both_directions(self):
        doctor_one = Doctor.objects.create(
            name="Linked Doctor One", specialty="Cardiology", rating="A+",
            representative=self.rep, area=self.area,
        )
        doctor_two = Doctor.objects.create(
            name="Linked Doctor Two", specialty="Dermatology", rating="B",
            representative=self.rep, area=self.area,
        )
        pharmacy = Pharmacy.objects.create(
            name="Linked Pharmacy", representative=self.rep, area=self.area,
        )
        pharmacy.related_doctors.add(doctor_one, doctor_one, doctor_two)
        self.authenticate(self.general_user)

        with CaptureQueriesContext(connection) as queries:
            detail = self.client.get(reverse("pharmacy-detail", args=[pharmacy.pk]))
        self.assertEqual(detail.status_code, status.HTTP_200_OK)
        self.assertLessEqual(len(queries), 5)
        related = detail.data["related_doctors"]
        self.assertEqual([row["id"] for row in related], [doctor_one.pk, doctor_two.pk])
        self.assertEqual(related[0]["classification"], "A+")
        self.assertEqual(related[0]["specialty"], "Cardiology")
        self.assertEqual(related[0]["area_name"], self.area.name)

        with CaptureQueriesContext(connection) as doctor_queries:
            doctor_detail = self.client.get(
                reverse("doctor-detail", args=[doctor_one.pk])
            )
        self.assertEqual(
            [row["id"] for row in doctor_detail.data["related_pharmacies"]],
            [pharmacy.pk],
        )
        self.assertLessEqual(len(doctor_queries), 5)

        response = self.client.patch(
            reverse("pharmacy-detail", args=[pharmacy.pk]),
            {"related_doctor_ids": [doctor_two.pk]},
            format="json",
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        refreshed = self.client.get(reverse("pharmacy-detail", args=[pharmacy.pk]))
        self.assertEqual(
            [row["id"] for row in refreshed.data["related_doctors"]],
            [doctor_two.pk],
        )
        removed = self.client.get(reverse("doctor-detail", args=[doctor_one.pk]))
        self.assertEqual(removed.status_code, status.HTTP_200_OK)
        self.assertEqual(removed.data["related_pharmacies"], [])

    def test_related_customer_visibility_is_not_widened(self):
        other_doctor = Doctor.objects.create(
            name="Other Manager Doctor", representative=self.other_rep,
            area=self.other_area,
        )
        pharmacy = Pharmacy.objects.create(
            name="Representative Pharmacy", representative=self.rep, area=self.area,
        )
        pharmacy.related_doctors.add(other_doctor)
        self.authenticate(self.rep_user)
        response = self.client.get(reverse("pharmacy-detail", args=[pharmacy.pk]))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["related_doctors"], [])
