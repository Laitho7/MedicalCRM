import json
from pathlib import Path

from django.contrib.auth.models import User
from django.test import TestCase

from .duplicate_resolution import linked_counts
from .management.commands.dry_run_duplicate_resolution import Command as DryRunCommand
from .models import Area, CustomerEvent, Doctor, Gift, Pharmacy, ProductQuestion, Representative, VisitReport


class DuplicateResolutionSafetyTests(TestCase):
    def setUp(self):
        area = Area.objects.create(name="Central")
        user = User.objects.create_user("rep-one")
        self.rep = Representative.objects.create(user=user, area=area)
        self.area = area

    def test_any_history_blocks_deletion(self):
        pharmacy = Pharmacy.objects.create(name="Duplicate", area=self.area, representative=self.rep)
        VisitReport.objects.create(pharmacy=pharmacy, representative=self.rep, visit_date="2026-01-01", report="history")
        Gift.objects.create(pharmacy=pharmacy, representative=self.rep, gift_type="sample", gift_date="2026-01-02")
        CustomerEvent.objects.create(pharmacy=pharmacy, representative=self.rep, title="event", event_date="2026-01-03")
        counts = linked_counts("pharmacy", pharmacy.pk)
        self.assertEqual(counts["visit_reports"], 1)
        self.assertEqual(counts["gifts"], 1)
        self.assertEqual(counts["events"], 1)
        self.assertGreater(counts["linked_total"], 0)

    def test_empty_duplicate_is_the_only_deletable_case(self):
        pharmacy = Pharmacy.objects.create(name="Empty duplicate", area=self.area, representative=self.rep)
        self.assertEqual(linked_counts("pharmacy", pharmacy.pk)["linked_total"], 0)

    def test_dry_run_is_proposal_only_and_includes_rating_update(self):
        Pharmacy.objects.create(pk=155, name="Ghfarji", area=self.area, representative=self.rep)
        Pharmacy.objects.create(pk=2501, name="Ghfarji", area=self.area, representative=self.rep)
        Pharmacy.objects.create(pk=2502, name="Ghfarji", area=self.area, representative=self.rep)
        Pharmacy.objects.create(pk=301, name="Artouz", area=self.area, representative=self.rep)
        Pharmacy.objects.create(pk=2498, name="Artouz", area=self.area, representative=self.rep)
        Pharmacy.objects.create(pk=872, name="Ishraqat", area=self.area, representative=self.rep, rating="A+")
        Pharmacy.objects.create(pk=909, name="Ishraqat", area=self.area, representative=self.rep)
        Doctor.objects.create(pk=187, name="Enam", area=self.area, representative=self.rep, rating="B")
        Doctor.objects.create(pk=455, name="Enam", area=self.area, representative=self.rep, rating="B")
        directory = Path.cwd() / "reconciliation" / "test-duplicate-resolution"
        directory.mkdir(parents=True, exist_ok=True)
        try:
            preflight = directory / "preflight.json"
            preflight.write_text(json.dumps({"deletable_duplicate_ids": [2501, 2502, 2498, 909]}), encoding="utf-8")
            output = directory / "dry-run.json"
            DryRunCommand().handle(output=output, preflight=preflight)
            payload = json.loads(output.read_text(encoding="utf-8"))
        finally:
            preflight.unlink(missing_ok=True)
            output.unlink(missing_ok=True)
            output.with_suffix(".xlsx").unlink(missing_ok=True)
            directory.rmdir()
        self.assertFalse(payload["production_writes"])
        self.assertEqual(payload["rating_updates"][0]["to"], "A")
        self.assertEqual(Pharmacy.objects.get(pk=872).rating, "A+")
