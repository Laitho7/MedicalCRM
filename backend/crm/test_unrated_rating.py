from django.test import TestCase
from django.contrib.auth.models import User

from .models import Area, Doctor, Manager, Pharmacy, Representative


class UnratedCustomerRatingTests(TestCase):
    def setUp(self):
        self.area = Area.objects.create(name="Area")
        manager_user = User.objects.create_user("manager")
        manager = Manager.objects.create(user=manager_user)
        rep_user = User.objects.create_user("rep")
        self.rep = Representative.objects.create(user=rep_user, manager=manager, area=self.area)

    def test_unrated_is_an_explicit_valid_rating_for_both_customer_types(self):
        doctor = Doctor.objects.create(name="Doctor", representative=self.rep, area=self.area, rating="UNRATED")
        pharmacy = Pharmacy.objects.create(name="Pharmacy", representative=self.rep, area=self.area, rating="UNRATED")
        self.assertEqual(doctor.rating, "UNRATED")
        self.assertEqual(pharmacy.rating, "UNRATED")

    def test_existing_ratings_are_not_changed(self):
        doctor = Doctor.objects.create(name="Doctor", representative=self.rep, area=self.area, rating="A+")
        pharmacy = Pharmacy.objects.create(name="Pharmacy", representative=self.rep, area=self.area, rating="C")
        doctor.name = "Doctor corrected"
        pharmacy.name = "Pharmacy corrected"
        doctor.save(update_fields=["name"])
        pharmacy.save(update_fields=["name"])
        self.assertEqual(Doctor.objects.get(pk=doctor.pk).rating, "A+")
        self.assertEqual(Pharmacy.objects.get(pk=pharmacy.pk).rating, "C")
