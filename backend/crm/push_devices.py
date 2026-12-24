from django.db import IntegrityError, transaction
from django.utils import timezone

from .models import PushDevice


def register_push_device(*, user, validated_data):
    try:
        return _register_push_device(user=user, validated_data=validated_data)
    except IntegrityError:
        # A simultaneous token/FID registration may win the unique-key race.
        # Retry from a fresh transaction and bind the installation once.
        return _register_push_device(user=user, validated_data=validated_data)


@transaction.atomic
def _register_push_device(*, user, validated_data):
    installation_id = validated_data["firebase_installation_id"]
    token = validated_data.get("fcm_registration_token")
    now = timezone.now()

    # An inactive registration may have been rejected by FCM or logged out.
    # Keep legacy reactivation behavior, but let updated clients renew their
    # own installation rather than repeatedly submitting a stale identifier.
    previous = PushDevice.objects.select_for_update().filter(
        firebase_installation_id=installation_id,
    ).first()
    refresh_required = bool(
        previous and not previous.is_active and previous.user_id == user.pk
        and previous.fcm_registration_token == token
    )

    # Serialize rows involved in token rotation/account switching where present.
    if token:
        PushDevice.objects.select_for_update().filter(
            fcm_registration_token=token
        ).exclude(firebase_installation_id=installation_id).update(
            fcm_registration_token=None
        )
    device, _ = PushDevice.objects.update_or_create(
        firebase_installation_id=installation_id,
        defaults={
            "user": user,
            "fcm_registration_token": token,
            "platform": validated_data["platform"],
            "is_active": True,
            "last_seen_at": now,
        },
    )
    device.registration_refresh_required = refresh_required
    return device


def unregister_push_device(*, user, installation_id):
    return PushDevice.objects.filter(
        user=user,
        firebase_installation_id=installation_id,
        is_active=True,
    ).update(is_active=False)
