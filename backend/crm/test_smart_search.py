from datetime import date

from django.test import SimpleTestCase

from .smart_search import normalize_search_text, parse_search_date, phone_search_digits
from .tests import CRMAPITestCase
from .models import Doctor, VisitReport
from django.urls import reverse


class SmartSearchNormalizationTests(SimpleTestCase):
    def test_arabic_equivalents_and_compound_names(self):
        self.assertEqual(normalize_search_text("أَحْمَد"), "احمد")
        self.assertEqual(normalize_search_text("فاطمـة"), "فاطمه")
        self.assertEqual(normalize_search_text("محمد عبدالرحمن"), "محمد عبدالرحمن")

    def test_digits_phone_and_dates(self):
        self.assertEqual(phone_search_digits("+963 (099) 123-456"), "963099123456")
        self.assertEqual(parse_search_date("٢٠٢٦/٠٣/٠٧"), date(2026, 3, 7))
        self.assertEqual(parse_search_date("07-03-2026"), date(2026, 3, 7))
        self.assertIsNone(parse_search_date("03-07-26"))
        self.assertIsNone(parse_search_date("31/02/2026"))

    def test_punctuation_case_and_spacing(self):
        self.assertEqual(normalize_search_text("  Rama-KABBANI  "), "rama kabbani")
        self.assertEqual(normalize_search_text("José  García"), "jose garcia")


class SmartSearchEndpointRegressionTests(CRMAPITestCase):
    def test_date_search_formats_are_exact_and_invalid_dates_do_not_match(self):
        self.authenticate(self.general_user)
        report=VisitReport.objects.create(doctor=self.doctor, representative=self.rep, visit_date=date(2026,3,7),report='Date fixture')
        for query in ['2026-03-07','2026/03/07',r'2026\03\07','07-03-2026','07/03/2026',r'07\03\2026','٢٠٢٦/٠٣/٠٧','۰۷ / ۰۳ / ۲۰۲۶']:
            with self.subTest(query=query):
                response=self.client.get(reverse('report-list-create'),{'search':query,'view':'all','page':1})
                self.assertEqual(response.status_code,200)
                self.assertEqual([row['id'] for row in response.data['results']],[report.id])
        for query in ['31/02/2026','03/07/26']:
            response=self.client.get(reverse('report-list-create'),{'search':query,'view':'all','page':1})
            self.assertEqual(response.data['count'],0)

    def test_empty_prefetched_viewer_state_does_not_query_per_report(self):
        from django.db.models import Prefetch
        from types import SimpleNamespace
        from .models import VisitReportUserState
        from .serializers import VisitReportSerializer
        report=VisitReport.objects.create(doctor=self.doctor,representative=self.rep,visit_date=date(2026,3,7))
        VisitReportUserState.objects.create(report=report,user=self.other_manager_user,is_read=True,is_bookmarked=True)
        report=VisitReport.objects.prefetch_related(Prefetch('user_states',queryset=VisitReportUserState.objects.filter(user=self.manager_user))).get(pk=report.pk)
        serializer=VisitReportSerializer(context={'request':SimpleNamespace(user=self.manager_user)})
        with self.assertNumQueries(0):
            self.assertFalse(serializer.get_is_read(report))
            self.assertFalse(serializer.get_is_bookmarked(report))

    def test_normalized_names_and_phone_formatting(self):
        self.authenticate(self.general_user)
        url=reverse('doctor-list-create')
        for stored, query in [('أَحْمَد','احمد'), ('José García','jose garcia'), ('محمد عبدالرحمن','محمد عبد الرحمن'), ('Rama Kabbani','Kabani Rama'), ('محمد','محمذ')]:
            doctor=Doctor.objects.create(name=stored, representative=self.rep)
            with self.subTest(query=query):
                response=self.client.get(url,{'search':query,'page':1})
                self.assertIn(doctor.id,[row['id'] for row in response.data['results']])
        doctor=Doctor.objects.create(name='Phone fixture',phone='(٠٩٩) 123-456',representative=self.rep)
        response=self.client.get(url,{'search':'099123456','page':1})
        self.assertEqual([row['id'] for row in response.data['results']],[doctor.id])
        response=self.client.get(url,{'search':'099123457','page':1})
        self.assertEqual(response.data['count'],0)

    def test_missing_extra_substituted_transposed_letters_and_exact_rank(self):
        exact = Doctor.objects.create(name='Muhamad', representative=self.rep)
        close = Doctor.objects.create(name='Muhammad', representative=self.rep)
        self.authenticate(self.general_user)
        url = reverse('doctor-list-create')
        response = self.client.get(url, {'search':'Muhamad', 'page':1,'page_size':1})
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data['count'], 2)
        self.assertEqual(response.data['results'][0]['id'], exact.id)
        second = self.client.get(url, {'search':'Muhamad','page':2,'page_size':1})
        self.assertEqual(second.data['results'][0]['id'],close.id)
        for query in ('Muhamamd', 'Muhammadd', 'Muhammxd'):
            with self.subTest(query=query):
                response=self.client.get(url, {'search':query,'page':1})
                self.assertIn(close.id, [row['id'] for row in response.data['results']])

    def test_combined_filters_preserve_reassigned_history_and_counts(self):
        self.authenticate(self.general_user)
        doctor=Doctor.objects.create(name='History regression', representative=self.rep, rating='A')
        for _ in range(2):
            VisitReport.objects.create(doctor=doctor, representative=self.other_rep,visit_date=date(2026,3,7),report='Submitted')
        VisitReport.objects.create(doctor=doctor,representative=self.rep,visit_date=date(2026,4,1),is_draft=True)
        params={'classification':'A,B','report_start':'07/03/2026','report_end':'2026-03-07','min_report_count':'1','max_report_count':'1','page':1,'page_size':1}
        response=self.client.get(reverse('doctor-list-create'),params)
        self.assertEqual(response.status_code,200)
        self.assertEqual(response.data['count'],1)
        row=response.data['results'][0]
        self.assertEqual(row['id'],doctor.id)
        self.assertEqual(row['last_qualifying_visit_date'],'2026-03-07')
        self.assertEqual(row['qualifying_report_count'],1)
        self.assertEqual(row['period_report_count'],1)

    def test_fuzzy_results_remain_permission_scoped(self):
        self.authenticate(self.rep_user)
        Doctor.objects.create(name='Muhammad',representative=self.other_rep)
        response=self.client.get(reverse('doctor-list-create'),{'search':'Muhamad','page':1})
        self.assertEqual(response.data['count'],0)
