from unittest.mock import patch

from django.db import OperationalError
from django.test import TestCase


class HealthzTests(TestCase):
    def test_healthz_confirms_database_availability_without_data(self):
        response = self.client.get("/healthz")

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {"status": "ok"})

    @patch("config.health.connection.ensure_connection", side_effect=OperationalError)
    def test_healthz_hides_database_failure_details(self, _ensure_connection):
        response = self.client.get("/healthz")

        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.json(), {"status": "unavailable"})
