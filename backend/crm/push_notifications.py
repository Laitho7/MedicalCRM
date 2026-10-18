import json
import logging

from django.conf import settings

from .models import Notification, PushDevice

logger = logging.getLogger(__name__)
ANDROID_NOTIFICATION_CHANNEL_ID = "gift_reminders"
WEB_PUSH_CLICK_LINK = "https://phi-plus-pwa.onrender.com/"


def _log_firebase_failure(error, platform="unknown"):
    from firebase_admin import exceptions

    # Never interpolate provider text: it may contain credentials or payloads.
    code = getattr(error, "code", None)
    safe_codes = {
        "ABORTED", "ALREADY_EXISTS", "CANCELLED", "CONFLICT", "DATA_LOSS",
        "DEADLINE_EXCEEDED", "FAILED_PRECONDITION", "INTERNAL", "INVALID_ARGUMENT",
        "NOT_FOUND", "OUT_OF_RANGE", "PERMISSION_DENIED", "RESOURCE_EXHAUSTED",
        "UNAUTHENTICATED", "UNAVAILABLE", "UNKNOWN",
    }
    logger.warning(
        "Firebase push failure platform=%s code=%s exception=%s message=[REDACTED]",
        platform,
        code if isinstance(error, exceptions.FirebaseError) and code in safe_codes else "UNKNOWN",
        type(error).__name__,
    )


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
    profile = notification.representative or notification.manager or notification.product_manager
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
                # FCM delivery requires the registration token. The Firebase
                # Installations ID is only used to identify the device row.
                message_kwargs = {
                    "notification": messaging.Notification(
                        title=notification.title,
                        body=notification.message,
                    ),
                    "data": data,
                    "token": device.fcm_registration_token,
                }
                if device.platform == PushDevice.PLATFORM_ANDROID:
                    message_kwargs["android"] = messaging.AndroidConfig(
                        notification=messaging.AndroidNotification(
                            channel_id=ANDROID_NOTIFICATION_CHANNEL_ID,
                        )
                    )
                elif device.platform == PushDevice.PLATFORM_WEB:
                    # Keep the top-level notification for the existing worker.
                    # Do not set WebpushConfig.notification: the worker's
                    # onBackgroundMessage handler already calls showNotification.
                    message_kwargs["webpush"] = messaging.WebpushConfig(
                        fcm_options=messaging.WebpushFCMOptions(
                            link=WEB_PUSH_CLICK_LINK,
                        )
                    )

                messaging.send(
                    messaging.Message(**message_kwargs),
                    app=app,
                )
                logger.info(
                    "Firebase push accepted platform=%s",
                    device.platform,
                )
            except messaging.UnregisteredError as error:
                _log_firebase_failure(error, device.platform)
                # An older send must not invalidate a refreshed registration.
                PushDevice.objects.filter(
                    pk=device.pk,
                    user_id=device.user_id,
                    firebase_installation_id=device.firebase_installation_id,
                    fcm_registration_token=device.fcm_registration_token,
                    last_seen_at=device.last_seen_at,
                    updated_at=device.updated_at,
                ).update(is_active=False)
            except Exception as error:
                _log_firebase_failure(error, device.platform)
    except Exception as error:
        _log_firebase_failure(error)
