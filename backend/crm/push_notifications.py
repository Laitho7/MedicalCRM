import json
import logging

from django.conf import settings

from .models import Notification, PushDevice

logger = logging.getLogger(__name__)


def _firebase_app():
    import firebase_admin
    from firebase_admin import credentials

    try:
        return firebase_admin.get_app()
    except ValueError:
        options = {}
        if settings.FIREBASE_PROJECT_ID:
            options["projectId"] = settings.FIREBASE_PROJECT_ID
        if settings.FIREBASE_SERVICE_ACCOUNT_JSON:
            credential = credentials.Certificate(
                json.loads(settings.FIREBASE_SERVICE_ACCOUNT_JSON)
            )
            return firebase_admin.initialize_app(credential, options or None)
        return firebase_admin.initialize_app(options=options or None)


def _recipient_user(notification):
    profile = notification.representative or notification.manager
    if profile is None or not profile.is_active or not profile.user.is_active:
        return None
    return profile.user


def send_notification_push(notification_id):
    if not settings.FIREBASE_PUSH_ENABLED:
        return
    try:
        notification = Notification.objects.select_related(
            "representative__user", "manager__user"
        ).get(pk=notification_id)
        user = _recipient_user(notification)
        if user is None:
            return
        devices = list(PushDevice.objects.filter(user=user, is_active=True))
        if not devices:
            return
        from firebase_admin import messaging

        app = _firebase_app()
        data = {
            "notification_id": str(notification.pk),
            "notification_type": notification.notification_type,
        }
        if notification.event_date:
            data["event_date"] = notification.event_date.isoformat()
        for device in devices:
            try:
                # firebase-admin 7.5.0 supports FID; one destination per message.
                messaging.send(
                    messaging.Message(
                        notification=messaging.Notification(
                            title=notification.title,
                            body=notification.message,
                        ),
                        data=data,
                        fid=device.firebase_installation_id,
                    ),
                    app=app,
                )
            except messaging.UnregisteredError:
                PushDevice.objects.filter(pk=device.pk).update(is_active=False)
            except messaging.SenderIdMismatchError:
                logger.error("Firebase sender/project mismatch during push delivery")
            except Exception:
                logger.warning("Transient Firebase push delivery failure")
    except Exception:
        logger.error("Firebase push dispatch could not be initialized")
