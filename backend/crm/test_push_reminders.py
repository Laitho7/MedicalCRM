from datetime import date, timedelta, datetime, timezone as dt_timezone
import io
from concurrent.futures import ThreadPoolExecutor
from unittest import skipUnless
from unittest.mock import patch

from django.contrib.auth.models import User
from django.db import close_old_connections, connection
from django.test import TestCase, TransactionTestCase, override_settings
from django.utils import timezone
from django.core.management import call_command
from django.core.management.base import CommandError
from django.urls import reverse
from firebase_admin import exceptions as firebase_exceptions, messaging
from rest_framework.test import APITestCase

from .models import (
    Area,
    CustomerEvent,
    Doctor,
    Gift,
    Manager,
    Notification,
    PushDevice,
    Representative,
)
from .push_notifications import send_notification_push
from .push_devices import register_push_device
from .services import create_notification_if_missing, generate_due_notifications


class ReminderFixtureMixin:
    def create_fixture(self):
        self.area = Area.objects.create(name="Reminder Area")
        self.manager_user = User.objects.create_user("reminder-manager")
        self.manager = Manager.objects.create(user=self.manager_user)
        self.general_user = User.objects.create_user("reminder-general")
        self.general_manager = Manager.objects.create(
            user=self.general_user,
            role=Manager.ROLE_GENERAL_MANAGER,
        )
        self.rep_user = User.objects.create_user("reminder-rep")
        self.rep = Representative.objects.create(
            user=self.rep_user, manager=self.manager, area=self.area
        )
        self.doctor = Doctor.objects.create(
            name="Reminder Doctor",
            representative=self.rep,
            area=self.area,
            is_supportive=True,
        )

    def gift(self, target, **kwargs):
        values = {
            "doctor": self.doctor,
            "representative": self.rep,
            "gift_type": "Samples",
            "gift_date": target,
        }
        values.update(kwargs)
        return Gift.objects.create(**values)

    def event(self, target, **kwargs):
        values = {
            "doctor": self.doctor,
            "representative": self.rep,
            "event_type": CustomerEvent.EVENT_BIRTHDAY,
            "title": "Birthday",
            "event_date": target,
            "repeats_annually": False,
        }
        values.update(kwargs)
        return CustomerEvent.objects.create(**values)


class ReminderSchedulingTests(ReminderFixtureMixin, TestCase):
    def setUp(self):
        self.create_fixture()
        self.today = date(2026, 9, 10)

    @override_settings(TIME_ZONE="Asia/Damascus")
    def test_generation_uses_damascus_local_date(self):
        gift = self.gift(date(2026, 9, 15))
        with patch(
            "crm.services.timezone.now",
            return_value=datetime(2026, 9, 14, 21, 30, tzinfo=dt_timezone.utc),
        ):
            self.assertEqual(generate_due_notifications(), 2)
        self.assertTrue(Notification.objects.filter(event_date=gift.gift_date).exists())

    def test_repeated_same_day_run_is_idempotent(self):
        self.gift(date(2026, 9, 15))
        with patch("crm.services.timezone.localdate", return_value=date(2026, 9, 8)):
            self.assertEqual(generate_due_notifications(), 2)
            self.assertEqual(generate_due_notifications(), 0)
        self.assertEqual(Notification.objects.count(), 2)

    def test_cancelled_gift_is_excluded_from_overdue_reminders(self):
        self.gift(self.today - timedelta(days=1), cancelled=True)
        self.assertEqual(generate_due_notifications(today=self.today), 0)
        self.assertFalse(Notification.objects.exists())

    def test_management_command_runs_generation_workflow(self):
        with patch(
            "crm.management.commands.generate_due_notifications.generate_due_notifications",
            return_value=3,
        ) as generate:
            out = io.StringIO()
            call_command("generate_due_notifications", stdout=out)
        generate.assert_called_once_with()
        self.assertIn("Created: 3", out.getvalue())

    def test_preflight_is_read_only_and_does_not_send_pushes(self):
        overdue = self.gift(self.today - timedelta(days=2))
        self.event(self.today)
        PushDevice.objects.create(
            user=self.rep_user,
            firebase_installation_id="preflight-installation",
            fcm_registration_token="preflight-token",
            platform=PushDevice.PLATFORM_ANDROID,
            last_seen_at=timezone.now(),
        )
        Notification.objects.create(
            representative=self.rep,
            notification_type=Notification.TYPE_GIFT,
            source_key=f"gift:{overdue.id}:gift:{overdue.gift_date.isoformat()}",
            title="Existing",
            message="Existing",
            event_date=overdue.gift_date,
        )

        notification_count = Notification.objects.count()
        push_device_count = PushDevice.objects.count()
        output = io.StringIO()
        with patch(
            "crm.management.commands.preflight_due_notifications.timezone.localdate",
            return_value=self.today,
        ), patch("crm.push_notifications.send_notification_push") as send_push:
            call_command("preflight_due_notifications", stdout=output)

        text = output.getvalue()
        self.assertIn("candidate_notification_rows=4", text)
        self.assertIn("existing_candidate_rows=1", text)
        self.assertIn("would_create_rows=3", text)
        self.assertIn("overdue_undelivered_gifts=1", text)
        self.assertIn("overdue_rows_would_create=1", text)
        self.assertIn("planned.gift.representative=1", text)
        self.assertIn("planned.birthday.manager=1", text)
        self.assertIn("idempotent_second_run_would_create_rows=0", text)
        self.assertNotIn(self.doctor.name, text)
        self.assertNotIn("preflight-token", text)
        self.assertEqual(Notification.objects.count(), notification_count)
        self.assertEqual(PushDevice.objects.count(), push_device_count)
        send_push.assert_not_called()

    def test_targeted_command_processes_only_selected_gift(self):
        selected = self.gift(date(2026, 9, 15))
        unrelated = self.gift(date(2026, 9, 1))
        with patch(
            "crm.management.commands.generate_due_notifications.timezone.localdate",
            return_value=date(2026, 9, 15),
        ), patch(
            "crm.services.timezone.localdate",
            return_value=date(2026, 9, 15),
        ):
            call_command("generate_due_notifications", gift_id=selected.pk)
        self.assertEqual(
            Notification.objects.filter(source_key__contains=f"gift:{selected.pk}:").count(),
            2,
        )
        self.assertFalse(
            Notification.objects.filter(source_key__contains=f"gift:{unrelated.pk}:").exists()
        )

    def test_targeted_command_rejects_missing_or_ineligible_gift(self):
        with self.assertRaises(CommandError):
            call_command("generate_due_notifications", gift_id=999999)
        delivered = self.gift(date(2026, 9, 15), delivered=True)
        with patch(
            "crm.management.commands.generate_due_notifications.timezone.localdate",
            return_value=date(2026, 9, 15),
        ), self.assertRaises(CommandError):
            call_command("generate_due_notifications", gift_id=delivered.pk)
        self.assertFalse(Notification.objects.exists())


class MultiStageReminderTests(ReminderFixtureMixin, TestCase):
    def setUp(self):
        self.create_fixture()
        self.today = date(2026, 9, 7)

    def test_gift_all_stages_have_distinct_idempotent_keys_and_target_date(self):
        gift = self.gift(self.today + timedelta(days=7))
        expected = {7: "before7", 3: "before3", 1: "before1", 0: None}
        for offset, suffix in expected.items():
            run_date = gift.gift_date - timedelta(days=offset)
            self.assertEqual(generate_due_notifications(today=run_date), 2)
            self.assertEqual(generate_due_notifications(today=run_date), 0)
            key = f"gift:{gift.id}:gift:{gift.gift_date.isoformat()}"
            if suffix:
                key += f":{suffix}"
            rows = Notification.objects.filter(source_key=key)
            self.assertEqual(rows.count(), 2)
            self.assertEqual({row.event_date for row in rows}, {gift.gift_date})
        self.assertEqual(
            set(Notification.objects.values_list("representative_id", flat=True)),
            {self.rep.id, None},
        )
        self.assertFalse(
            Notification.objects.filter(
                manager__role=Manager.ROLE_GENERAL_MANAGER
            ).exists()
        )

    def test_legacy_same_day_gift_key_prevents_upgrade_duplicate(self):
        gift = self.gift(self.today)
        key = f"gift:{gift.id}:gift:{self.today.isoformat()}"
        Notification.objects.create(
            representative=self.rep,
            notification_type=Notification.TYPE_GIFT,
            source_key=key,
            title="Legacy",
            message="Legacy",
            event_date=self.today,
        )
        self.assertEqual(generate_due_notifications(today=self.today), 1)
        self.assertEqual(Notification.objects.filter(source_key=key).count(), 2)

    def test_delivered_and_missed_early_stages_do_not_generate(self):
        self.gift(self.today + timedelta(days=3), delivered=True)
        undelivered = self.gift(self.today + timedelta(days=2))
        self.assertEqual(generate_due_notifications(today=self.today), 0)
        self.assertFalse(
            Notification.objects.filter(source_key__contains=f"gift:{undelivered.id}:").exists()
        )

    def test_periodic_gift_uses_same_schedule_without_advancing(self):
        gift = self.gift(
            self.today + timedelta(days=7),
            is_periodic=True,
            recurrence_frequency=Gift.RECURRENCE_MONTHLY,
            next_reminder_date=self.today + timedelta(days=30),
        )
        self.assertEqual(generate_due_notifications(today=self.today), 2)
        gift.refresh_from_db()
        self.assertEqual(gift.next_reminder_date, self.today + timedelta(days=30))
        self.assertTrue(
            Notification.objects.filter(
                notification_type=Notification.TYPE_RECURRING_GIFT,
                source_key__endswith=":before7",
            ).exists()
        )

    def test_delivery_after_first_stage_stops_later_stages(self):
        gift = self.gift(self.today + timedelta(days=7))
        self.assertEqual(generate_due_notifications(today=self.today), 2)
        gift.delivered = True
        gift.save(update_fields=["delivered"])
        self.assertEqual(
            generate_due_notifications(today=self.today + timedelta(days=4)), 0
        )

    def test_overdue_gift_is_created_once_and_clearly_overdue(self):
        gift = self.gift(self.today - timedelta(days=2))
        self.assertEqual(generate_due_notifications(today=self.today), 2)
        self.assertEqual(generate_due_notifications(today=self.today + timedelta(days=1)), 0)
        rows = Notification.objects.filter(source_key__startswith=f"gift:{gift.id}:")
        self.assertEqual(rows.count(), 2)
        self.assertTrue(all("overdue" in row.message for row in rows))

    def test_one_off_event_all_stages_and_manager_opt_out(self):
        event = self.event(self.today + timedelta(days=7), notify_manager=False)
        for offset in (7, 3, 1, 0):
            self.assertEqual(
                generate_due_notifications(today=event.event_date - timedelta(days=offset)),
                1,
            )
        self.assertEqual(Notification.objects.filter(representative=self.rep).count(), 4)
        self.assertFalse(Notification.objects.filter(manager=self.manager).exists())

    def test_gift_routine_reminder_excludes_assigned_general_manager(self):
        self.rep.manager = self.general_manager
        self.rep.save(update_fields=["manager"])
        self.gift(self.today)

        self.assertEqual(generate_due_notifications(today=self.today), 1)
        self.assertEqual(Notification.objects.filter(representative=self.rep).count(), 1)
        self.assertFalse(
            Notification.objects.filter(manager=self.general_manager).exists()
        )

    def test_event_routine_reminder_excludes_assigned_general_manager(self):
        self.rep.manager = self.general_manager
        self.rep.save(update_fields=["manager"])
        self.event(
            self.today,
            event_type=CustomerEvent.EVENT_PRIVATE,
            notify_manager=True,
        )

        self.assertEqual(generate_due_notifications(today=self.today), 1)
        self.assertEqual(Notification.objects.filter(representative=self.rep).count(), 1)
        self.assertFalse(
            Notification.objects.filter(manager=self.general_manager).exists()
        )

    def test_routine_reminders_include_assigned_non_gm_manager(self):
        self.gift(self.today)
        self.event(self.today, notify_manager=True)

        self.assertEqual(generate_due_notifications(today=self.today), 4)
        self.assertEqual(Notification.objects.filter(representative=self.rep).count(), 2)
        self.assertEqual(Notification.objects.filter(manager=self.manager).count(), 2)

    def test_legacy_event_key_and_no_missed_same_day_event(self):
        event = self.event(self.today)
        key = f"event:{event.id}:birthday:{self.today.isoformat()}"
        Notification.objects.create(
            representative=self.rep,
            source_key=key,
            notification_type=Notification.TYPE_BIRTHDAY,
            title="Legacy",
            message="Legacy",
            event_date=self.today,
        )
        self.assertEqual(generate_due_notifications(today=self.today), 1)
        self.assertEqual(generate_due_notifications(today=self.today + timedelta(days=1)), 0)

    def test_annual_event_crosses_year_and_leap_day_is_safe(self):
        annual = self.event(date(2000, 1, 3), repeats_annually=True)
        self.assertEqual(generate_due_notifications(today=date(2025, 12, 27)), 2)
        row = Notification.objects.filter(representative=self.rep).get()
        self.assertEqual(row.event_date, date(2026, 1, 3))
        Notification.objects.all().delete()
        annual.delete()
        self.event(date(2000, 2, 29), repeats_annually=True)
        self.assertEqual(generate_due_notifications(today=date(2027, 2, 22)), 0)
        self.assertEqual(generate_due_notifications(today=date(2028, 2, 22)), 2)


class PushDeviceApiTests(ReminderFixtureMixin, APITestCase):
    def setUp(self):
        self.create_fixture()
        self.payload = {
            "firebase_installation_id": "installation-one",
            "fcm_registration_token": "token-one",
            "platform": "android",
        }

    def test_register_requires_auth_and_derives_current_user(self):
        self.assertEqual(
            self.client.post(reverse("push-device-register"), self.payload).status_code,
            401,
        )
        self.client.force_authenticate(self.rep_user)
        self.assertEqual(
            self.client.post(reverse("push-device-register"), self.payload).status_code,
            200,
        )
        self.assertEqual(PushDevice.objects.get().user, self.rep_user)

    def test_registration_is_idempotent_rotates_token_and_rebinds_account(self):
        self.client.force_authenticate(self.rep_user)
        self.client.post(reverse("push-device-register"), self.payload)
        self.payload["fcm_registration_token"] = "token-two"
        self.client.post(reverse("push-device-register"), self.payload)
        self.assertEqual(PushDevice.objects.count(), 1)
        self.assertEqual(PushDevice.objects.get().fcm_registration_token, "token-two")
        self.client.force_authenticate(self.manager_user)
        self.client.post(reverse("push-device-register"), self.payload)
        self.assertEqual(PushDevice.objects.count(), 1)
        self.assertEqual(PushDevice.objects.get().user, self.manager_user)

    def test_inactive_same_registration_requests_one_client_refresh(self):
        self.client.force_authenticate(self.rep_user)
        self.client.post(reverse("push-device-register"), self.payload)
        device = PushDevice.objects.get()
        device.is_active = False
        device.save(update_fields=["is_active"])

        response = self.client.post(reverse("push-device-register"), self.payload)

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["refresh_required"], True)
        device.refresh_from_db()
        self.assertTrue(device.is_active)

    def test_unregister_is_scoped_and_idempotent(self):
        PushDevice.objects.create(
            user=self.manager_user,
            firebase_installation_id="installation-one",
            platform="android",
            last_seen_at="2026-09-07T00:00:00Z",
        )
        self.client.force_authenticate(self.rep_user)
        url = reverse("push-device-unregister")
        self.assertEqual(self.client.post(url, self.payload).status_code, 200)
        self.assertTrue(PushDevice.objects.get().is_active)
        self.client.force_authenticate(self.manager_user)
        self.assertEqual(self.client.post(url, self.payload).status_code, 200)
        self.assertEqual(self.client.post(url, self.payload).status_code, 200)
        self.assertFalse(PushDevice.objects.get().is_active)


class PushTransportTests(ReminderFixtureMixin, TransactionTestCase):
    def setUp(self):
        self.create_fixture()

    def _notification(self):
        return Notification.objects.create(
            representative=self.rep,
            notification_type=Notification.TYPE_GIFT,
            source_key="transport-test",
            title="Reminder",
            message="Body",
            event_date=date(2026, 9, 7),
        )

    @override_settings(FIREBASE_PUSH_ENABLED=False)
    def test_disabled_push_never_initializes_firebase(self):
        with patch("crm.push_notifications._firebase_app") as initialize:
            send_notification_push(self._notification().id)
        initialize.assert_not_called()

    def test_new_notification_pushes_once_but_existing_does_not(self):
        with patch("crm.push_notifications.send_notification_push") as send:
            create_notification_if_missing(
                representative=self.rep,
                notification_type=Notification.TYPE_GIFT,
                source_key="new-helper",
                title="Title",
                message="Message",
            )
            create_notification_if_missing(
                representative=self.rep,
                notification_type=Notification.TYPE_GIFT,
                source_key="new-helper",
                title="Title",
                message="Message",
            )
        send.assert_called_once()

    def test_push_failure_does_not_rollback_notification(self):
        PushDevice.objects.create(
            user=self.rep_user,
            firebase_installation_id="failure-fid",
            platform="android",
            last_seen_at="2026-09-07T00:00:00Z",
        )
        with override_settings(FIREBASE_PUSH_ENABLED=True), patch(
            "crm.push_notifications._firebase_app"
        ), patch("firebase_admin.messaging.send", side_effect=RuntimeError("network")):
            create_notification_if_missing(
                representative=self.rep,
                notification_type=Notification.TYPE_GIFT,
                source_key="push-failure",
                title="Title",
                message="Message",
            )
        self.assertTrue(
            Notification.objects.filter(source_key="push-failure").exists()
        )

    @override_settings(FIREBASE_PUSH_ENABLED=True)
    def test_delivery_prefers_registration_token_once_with_safe_payload(self):
        PushDevice.objects.create(
            user=self.rep_user,
            firebase_installation_id="delivery-fid",
            fcm_registration_token="stored-token",
            platform="android",
            last_seen_at="2026-09-07T00:00:00Z",
        )
        notification = self._notification()
        with patch("crm.push_notifications._firebase_app"), patch(
            "firebase_admin.messaging.send"
        ) as send:
            send.return_value = "firebase-message-id"
            send_notification_push(notification.id)
        send.assert_called_once()
        message = send.call_args.args[0]
        self.assertEqual(message.token, "stored-token")
        self.assertIsNone(message.fid)
        self.assertEqual(message.data["notification_id"], str(notification.id))
        self.assertEqual(message.data["event_date"], "2026-09-07")

    @override_settings(FIREBASE_PUSH_ENABLED=True)
    def test_ios_delivery_has_display_notification_without_android_config(self):
        PushDevice.objects.create(
            user=self.rep_user,
            firebase_installation_id="ios-delivery-fid",
            fcm_registration_token=None,
            platform=PushDevice.PLATFORM_IOS,
            last_seen_at="2026-09-07T00:00:00Z",
        )
        notification = self._notification()
        with patch("crm.push_notifications._firebase_app"), patch(
            "firebase_admin.messaging.send"
        ) as send:
            send.return_value = "firebase-ios-message-id"
            send_notification_push(notification.id)

        message = send.call_args.args[0]
        self.assertEqual(message.fid, "ios-delivery-fid")
        self.assertIsNone(message.token)
        self.assertIsNotNone(message.notification)
        self.assertIsNone(message.android)

    @override_settings(FIREBASE_PUSH_ENABLED=True)
    def test_web_delivery_uses_worker_link_without_web_notification_duplicate(self):
        PushDevice.objects.create(
            user=self.rep_user,
            firebase_installation_id="web-delivery-fid",
            fcm_registration_token="web-stored-token",
            platform=PushDevice.PLATFORM_WEB,
            last_seen_at="2026-09-07T00:00:00Z",
        )
        notification = self._notification()
        with patch("crm.push_notifications._firebase_app"), patch(
            "firebase_admin.messaging.send"
        ) as send:
            send.return_value = "firebase-web-message-id"
            send_notification_push(notification.id)

        send.assert_called_once()
        message = send.call_args.args[0]
        self.assertEqual(message.token, "web-stored-token")
        self.assertIsNone(message.fid)
        self.assertIsNotNone(message.notification)
        self.assertIsNone(message.android)
        self.assertIsNotNone(message.webpush)
        self.assertIsNotNone(message.webpush.notification)
        self.assertEqual(message.webpush.notification.tag, str(notification.id))
        self.assertFalse(message.webpush.notification.renotify)
        self.assertEqual(
            message.webpush.fcm_options.link,
            f"https://phi-plus-pwa.onrender.com/?notification_id={notification.id}",
        )
        self.assertEqual(message.data["notification_id"], str(notification.id))
        self.assertEqual(message.data["event_date"], "2026-09-07")
        self.assertEqual(message.data["notification_title"], notification.title)
        self.assertEqual(message.data["notification_body"], notification.message)

    @override_settings(FIREBASE_PUSH_ENABLED=True)
    def test_fid_only_rows_are_valid_fcm_destinations(self):
        PushDevice.objects.create(
            user=self.rep_user,
            firebase_installation_id="fid-without-token",
            fcm_registration_token=None,
            platform=PushDevice.PLATFORM_ANDROID,
            last_seen_at="2026-09-07T00:00:00Z",
        )
        with patch("crm.push_notifications._firebase_app") as initialize, patch(
            "firebase_admin.messaging.send"
        ) as send:
            send_notification_push(self._notification().id)
        initialize.assert_called_once()
        send.assert_called_once()
        self.assertEqual(send.call_args.args[0].fid, "fid-without-token")

    @override_settings(FIREBASE_PUSH_ENABLED=True)
    def test_fid_target_rejection_does_not_deactivate_registration(self):
        device = PushDevice.objects.create(
            user=self.rep_user,
            firebase_installation_id="rejected-fid",
            fcm_registration_token=None,
            platform=PushDevice.PLATFORM_WEB,
            last_seen_at="2026-09-07T00:00:00Z",
        )
        with patch("crm.push_notifications._firebase_app"), patch(
            "firebase_admin.messaging.send",
            side_effect=messaging.UnregisteredError("fid not found"),
        ):
            send_notification_push(self._notification().id)

        device.refresh_from_db()
        self.assertTrue(device.is_active)

    @override_settings(FIREBASE_PUSH_ENABLED=True)
    def test_no_device_and_inactive_account_are_noops(self):
        notification = self._notification()
        with patch("crm.push_notifications._firebase_app") as initialize:
            send_notification_push(notification.id)
            self.rep.is_active = False
            self.rep.save(update_fields=["is_active"])
            PushDevice.objects.create(
                user=self.rep_user,
                firebase_installation_id="inactive-fid",
                platform="android",
                last_seen_at="2026-09-07T00:00:00Z",
            )
            send_notification_push(notification.id)
        initialize.assert_not_called()

    @override_settings(FIREBASE_PUSH_ENABLED=True)
    def test_old_unregistered_send_preserves_refreshed_device(self):
        notification = self._notification()
        payload = {
            "firebase_installation_id": "refresh-fid",
            "fcm_registration_token": "refresh-token",
            "platform": "android",
        }
        device = register_push_device(user=self.rep_user, validated_data=payload)

        def refresh_before_old_send_fails(*args, **kwargs):
            # Deterministically interleave registration after the send snapshot.
            register_push_device(user=self.rep_user, validated_data=payload)
            raise messaging.UnregisteredError("unregistered")

        with patch("crm.push_notifications._firebase_app"), patch(
            "firebase_admin.messaging.send", side_effect=refresh_before_old_send_fails
        ) as send:
            send_notification_push(notification.id)
        send.assert_called_once()
        previous_seen = device.last_seen_at
        device.refresh_from_db()
        self.assertGreater(device.last_seen_at, previous_seen)
        self.assertTrue(device.is_active)

    @override_settings(FIREBASE_PUSH_ENABLED=True)
    def test_failure_logs_class_and_code_without_provider_message(self):
        register_push_device(user=self.rep_user, validated_data={
            "firebase_installation_id": "private-fid",
            "fcm_registration_token": "private-token",
            "platform": "android",
        })
        error = messaging.UnregisteredError(
            "private-fid private-token credentials private-key Body"
        )
        with patch("crm.push_notifications._firebase_app"), patch(
            "firebase_admin.messaging.send", side_effect=error
        ), self.assertLogs("crm.push_notifications", level="WARNING") as logs:
            send_notification_push(self._notification().id)
        self.assertEqual(len(logs.output), 1)
        self.assertIn("code=NOT_FOUND exception=UnregisteredError message=[REDACTED]", logs.output[0])
        self.assertNotIn(str(error), logs.output[0])
        for private_value in ("private-fid", "private-token", "credentials", "private-key", "Body"):
            self.assertNotIn(private_value, logs.output[0])

    @override_settings(FIREBASE_PUSH_ENABLED=True)
    def test_invalid_device_deactivates_but_transient_failure_does_not(self):
        notification = self._notification()
        device = PushDevice.objects.create(
            user=self.rep_user,
            firebase_installation_id="invalid-fid",
            fcm_registration_token="invalid-token",
            platform="android",
            last_seen_at="2026-09-07T00:00:00Z",
        )
        with patch("crm.push_notifications._firebase_app", return_value=object()), patch(
            "firebase_admin.messaging.send",
            side_effect=messaging.UnregisteredError("unregistered"),
        ):
            send_notification_push(notification.id)
        device.refresh_from_db()
        self.assertFalse(device.is_active)
        retained_errors = [
            messaging.SenderIdMismatchError("sender mismatch"),
            firebase_exceptions.UnavailableError("service unavailable"),
            messaging.QuotaExceededError("quota"),
            firebase_exceptions.UnauthenticatedError("bad credentials"),
            firebase_exceptions.InternalError("server error"),
            RuntimeError("unknown"),
        ]
        for error in retained_errors:
            with self.subTest(error=type(error).__name__):
                device.is_active = True
                device.save(update_fields=["is_active"])
                with patch(
                    "crm.push_notifications._firebase_app", return_value=object()
                ), patch("firebase_admin.messaging.send", side_effect=error):
                    send_notification_push(notification.id)
                device.refresh_from_db()
                self.assertTrue(device.is_active)
                self.assertTrue(Notification.objects.filter(pk=notification.pk).exists())


@skipUnless(
    connection.vendor == "postgresql",
    "PostgreSQL PushDevice concurrency test",
)
class PostgreSQLPushDeviceConcurrencyTests(TransactionTestCase):
    reset_sequences = True

    def test_same_fid_concurrent_registration_keeps_one_row(self):
        user = User.objects.create_user("concurrent-push-user")
        payload = {
            "firebase_installation_id": "concurrent-fid",
            "fcm_registration_token": "concurrent-token",
            "platform": "android",
        }

        def register(_):
            close_old_connections()
            try:
                device = register_push_device(user=user, validated_data=payload)
                return device.firebase_installation_id
            finally:
                close_old_connections()

        with ThreadPoolExecutor(max_workers=2) as executor:
            results = list(executor.map(register, range(2)))

        self.assertEqual(results, ["concurrent-fid", "concurrent-fid"])
        self.assertEqual(
            PushDevice.objects.filter(firebase_installation_id="concurrent-fid").count(),
            1,
        )
        self.assertEqual(PushDevice.objects.get().user, user)

    def test_different_fids_same_token_concurrently_preserve_uniqueness(self):
        user = User.objects.create_user("concurrent-token-user")

        def register(installation_id):
            close_old_connections()
            try:
                device = register_push_device(
                    user=user,
                    validated_data={
                        "firebase_installation_id": installation_id,
                        "fcm_registration_token": "shared-token",
                        "platform": "android",
                    },
                )
                return device.firebase_installation_id
            finally:
                close_old_connections()

        installation_ids = ["concurrent-fid-one", "concurrent-fid-two"]
        with ThreadPoolExecutor(max_workers=2) as executor:
            results = list(executor.map(register, installation_ids))

        self.assertEqual(set(results), set(installation_ids))
        self.assertEqual(
            set(PushDevice.objects.values_list("firebase_installation_id", flat=True)),
            set(installation_ids),
        )
        self.assertEqual(
            PushDevice.objects.filter(fcm_registration_token="shared-token").count(),
            1,
        )
        self.assertFalse(PushDevice.objects.exclude(user=user).exists())
