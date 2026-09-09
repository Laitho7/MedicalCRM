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
    return device


def unregister_push_device(*, user, installation_id):
    return PushDevice.objects.filter(
        user=user,
        firebase_installation_id=installation_id,
        is_active=True,
    ).update(is_active=False)
