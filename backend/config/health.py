import logging

from django.db import connection
from django.http import JsonResponse


logger = logging.getLogger(__name__)


def healthz(request):
    """Return a non-sensitive liveness/readiness result for Render."""
    try:
        connection.ensure_connection()
        with connection.cursor() as cursor:
            cursor.execute("SELECT 1")
            cursor.fetchone()
    except Exception:
        logger.exception("Health check database query failed")
        return JsonResponse({"status": "unavailable"}, status=503)

    return JsonResponse({"status": "ok"})
