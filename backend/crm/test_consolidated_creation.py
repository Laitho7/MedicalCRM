from datetime import date
from unittest.mock import patch
from django.contrib.auth.models import User
from django.core.exceptions import ValidationError
from django.db import IntegrityError
from django.test import TransactionTestCase
from .models import Area, Representative, Doctor, Pharmacy, Gift, VisitReport, RATING_UNRATED, OPERATIONAL_STATUS_ACTIVE
from .consolidated_creation import create_atomic, protected_snapshot, prepared_instance

class ConsolidatedCreationTests(TransactionTestCase):
    def setUp(self):
        self.area = Area.objects.create(name='Test area')
        self.rep = Representative.objects.create(user=User.objects.create(username='test-rep'))
        self.existing = Doctor.objects.create(name='Preserved', rating='C', area=self.area)
        VisitReport.objects.create(doctor=self.existing, visit_date=date(2025, 1, 2), report='Exact report content')
        Gift.objects.create(doctor=self.existing, gift_date=date(2025, 1, 2), gift_type='Preserved gift')
        pharmacy = Pharmacy.objects.create(name='ExistingPharmacy', rating='B')
        self.existing.related_pharmacies.add(pharmacy)

    def row(self, kind, name, rating=RATING_UNRATED):
        return dict(review_row_id=name, customer_type=kind, source_name=name, source_area=self.area.name,
                    area_id=self.area.pk, representative_id=self.rep.pk, rating=rating, proposed_rating=rating)

    def test_43_real_orm_creations_defaults_and_preservation(self):
        before = protected_snapshot()
        rows = [self.row('doctor', f'Doctor{i}') for i in range(27)] + [self.row('pharmacy', f'Pharmacy{i}', 'A+') for i in range(16)]
        _, created = create_atomic(rows)
        self.assertEqual(len(created), 43)
        self.assertEqual(Doctor.objects.count(), 28)
        self.assertEqual(Pharmacy.objects.count(), 17)
        self.assertEqual(protected_snapshot({(r['model'], r['id']) for r in created}), before)
        for r in created:
            obj = (Doctor if r['model'] == 'crm.doctor' else Pharmacy).objects.get(pk=r['id'])
            self.assertIs(obj.interested_in_social_media, False)
            self.assertIsNone(obj.is_supportive)
            self.assertEqual(obj.operational_status, OPERATIONAL_STATUS_ACTIVE)

    def test_database_failure_rolls_back_previous_doctor_insert(self):
        before = protected_snapshot()
        original = Pharmacy.save
        def invalid_save(obj, *args, **kwargs):
            obj.interested_in_social_media = None
            return original(obj, *args, **kwargs)
        with patch.object(Pharmacy, 'save', invalid_save):
            with self.assertRaises(IntegrityError):
                create_atomic([self.row('doctor', 'First'), self.row('pharmacy', 'Second')])
        self.assertEqual(protected_snapshot(), before)

    def test_both_customer_types_accept_all_approved_ratings(self):
        rows = [self.row(kind, f'{kind}{i}', rating)
                for kind in ('doctor', 'pharmacy')
                for i, rating in enumerate(('A+', 'A', 'B', 'C', RATING_UNRATED))]
        _, created = create_atomic(rows)
        self.assertEqual([r['fields']['rating'] for r in created], [r['rating'] for r in rows])
        self.assertTrue(all(r['fields']['operational_status'] == OPERATIONAL_STATUS_ACTIVE for r in created))

    def test_missing_rating_reference_invalid_choice_and_length_excluded(self):
        for change in ({'rating': None}, {'rating': 'X'}, {'area_id': 999999}, {'source_name': 'a' * 151}):
            row = {**self.row('doctor', 'Invalid'), **change}
            before = protected_snapshot()
            with self.assertRaises(ValidationError):
                create_atomic([row])
            self.assertEqual(protected_snapshot(), before)

    def test_report_change_during_creation_causes_complete_rollback(self):
        before = protected_snapshot()
        original = Doctor.save
        def changing_save(obj, *args, **kwargs):
            result = original(obj, *args, **kwargs)
            VisitReport.objects.update(report='Simulated unwanted side effect')
            return result
        with patch.object(Doctor, 'save', changing_save):
            with self.assertRaisesMessage(RuntimeError, 'Existing/operational records changed'):
                create_atomic([self.row('doctor', 'SideEffect')])
        self.assertEqual(protected_snapshot(), before)

    def test_duplicate_and_defaultless_field_block_before_writes(self):
        with self.assertRaises(ValidationError):
            create_atomic([self.row('doctor', 'Preserved')])
        field = Doctor._meta.get_field('interested_in_social_media')
        from django.db.models import NOT_PROVIDED
        with patch.object(field, 'default', NOT_PROVIDED):
            with self.assertRaisesMessage(ValidationError, 'Required field without approved value/default'):
                prepared_instance(self.row('doctor', 'MissingDefault'))
