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
        # Use the registration token whenever the client supplied one. The
        # stored FID is a valid target only when the client has registered that
        # FID with FCM for this project; a Firebase Installations ID alone is
        # not proof of that delivery registration. FID-only rows remain
        # supported for clients that have completed the FID migration.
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
                target_field = "token" if device.fcm_registration_token else "fid"
                target_value = device.fcm_registration_token or device.firebase_installation_id
                message_kwargs = {
                    "data": dict(data),
                    target_field: target_value,
                }
                if device.platform in {
                    PushDevice.PLATFORM_ANDROID,
                    PushDevice.PLATFORM_IOS,
                    PushDevice.PLATFORM_WEB,
                }:
                    message_kwargs["notification"] = messaging.Notification(
                        title=notification.title,
                        body=notification.message,
                    )
                if device.platform == PushDevice.PLATFORM_ANDROID:
                    message_kwargs["android"] = messaging.AndroidConfig(
                        notification=messaging.AndroidNotification(
                            channel_id=ANDROID_NOTIFICATION_CHANNEL_ID,
                        )
                    )
                elif device.platform == PushDevice.PLATFORM_WEB:
                    # Keep data fields for the updated worker, while the
                    # top-level notification remains compatible with cached
                    # workers that rely on FCM's automatic display behavior.
                    message_kwargs["data"].update(
                        {
                            "notification_title": notification.title,
                            "notification_body": notification.message,
                        }
                    )
                    message_kwargs["webpush"] = messaging.WebpushConfig(
                        notification=messaging.WebpushNotification(
                            tag=str(notification.pk),
                            renotify=False,
                        ),
                        fcm_options=messaging.WebpushFCMOptions(
                            link=f"{WEB_PUSH_CLICK_LINK}?notification_id={notification.pk}",
                        )
                    )

                messaging.send(
                    messaging.Message(**message_kwargs),
                    app=app,
                )
                logger.info(
                    "Firebase push accepted_by_fcm platform=%s",
                    device.platform,
                )
            except messaging.UnregisteredError as error:
                _log_firebase_failure(error, device.platform)
                if target_field == "token":
                    # An older send must not invalidate a refreshed
                    # registration. Token failures may still represent a
                    # genuinely stale token, so retain the existing guarded
                    # deactivation and let the next client reconciliation
                    # request a fresh registration.
                    PushDevice.objects.filter(
                        pk=device.pk,
                        user_id=device.user_id,
                        firebase_installation_id=device.firebase_installation_id,
                        fcm_registration_token=device.fcm_registration_token,
                        last_seen_at=device.last_seen_at,
                        updated_at=device.updated_at,
                    ).update(is_active=False)
                else:
                    # Do not permanently deactivate a device because an FID
                    # target was rejected: the FID may be a Firebase
                    # Installations ID that is not yet an FCM target, while a
                    # later client reconciliation may provide a valid token.
                    logger.warning(
                        "Firebase FID target rejected; retaining registration platform=%s",
                        device.platform,
                    )
            except Exception as error:
                _log_firebase_failure(error, device.platform)
    except Exception as error:
        _log_firebase_failure(error)
