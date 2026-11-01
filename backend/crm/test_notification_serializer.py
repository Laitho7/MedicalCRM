from datetime import date

from django.urls import reverse
from rest_framework.authtoken.models import Token

from .models import CustomerEvent, Manager, Notification, ProductManager
from .serializers import NotificationSerializer
from .tests import CRMAPITestCase


class NotificationSerializerRegressionTests(CRMAPITestCase):
    def test_manager_recipient_type_returns_related_manager_role(self):
        notification = Notification.objects.create(
            manager=self.manager,
            notification_type=Notification.TYPE_OTHER,
            title="Manager recipient type regression",
            message="The related manager role must be serialized.",
        )

        self.assertEqual(
            NotificationSerializer(notification).data["recipient_type"],
            Manager.ROLE_MANAGER,
        )


class NotificationEndpointMatrixTests(CRMAPITestCase):
    def setUp(self):
        self.product_manager_user = self.general_user.__class__.objects.create_user(
            "notification-matrix-product-manager",
            password=self.password,
        )
        self.product_manager = ProductManager.objects.create(
            user=self.product_manager_user,
        )

        self.manager_notifications = {}
        self.representative_notifications = {}
        self.product_manager_notifications = {}

        for notification_type, _label in Notification.TYPE_CHOICES:
            self.manager_notifications[notification_type] = Notification.objects.create(
                manager=self.general_manager,
                notification_type=notification_type,
                title=f"Manager {notification_type}",
                message="Manager matrix fixture",
                is_read=notification_type == Notification.TYPE_REPORT,
            )
            self.representative_notifications[notification_type] = Notification.objects.create(
                representative=self.rep,
                notification_type=notification_type,
                title=f"Representative {notification_type}",
                message="Representative matrix fixture",
            )
            self.product_manager_notifications[notification_type] = Notification.objects.create(
                product_manager=self.product_manager,
                notification_type=notification_type,
                title=f"Product manager {notification_type}",
                message="Product manager matrix fixture",
                is_read=True,
            )

        deleted_source = CustomerEvent.objects.create(
            doctor=self.doctor,
            representative=self.rep,
            event_type=CustomerEvent.EVENT_BIRTHDAY,
            title="Deleted source event",
            event_date=date(2026, 11, 1),
        )
        deleted_source_id = deleted_source.pk
        deleted_source.delete()
        self.deleted_source_notification = Notification.objects.create(
            manager=self.general_manager,
            notification_type=Notification.TYPE_BIRTHDAY,
            source_key=f"event:{deleted_source_id}:birthday:deleted",
            title="Birthday from deleted source",
            message="Stale source-key matrix fixture",
            event_date=None,
        )
        self.null_recipient_notification = Notification.objects.create(
            notification_type=Notification.TYPE_OTHER,
            source_key="diagnostic:null-recipient",
            title="Nullable recipients",
            message="No recipient matrix fixture",
            event_date=None,
        )

    def test_all_recipient_scopes_list_with_expected_types_and_read_states(self):
        self._authenticate_http(self.general_user)
        manager_list = self.client.get(reverse("notification-list"))
        manager_count = self.client.get(reverse("notification-unread-count"))

        self.assertEqual(manager_list.status_code, 200)
        self.assertEqual(manager_count.status_code, 200)
        manager_by_id = {item["id"]: item for item in manager_list.data}
        expected_manager_ids = {
            notification.id
            for notification in self.manager_notifications.values()
        } | {self.deleted_source_notification.id}
        self.assertEqual(set(manager_by_id), expected_manager_ids)
        self.assertEqual(
            {
                item["recipient_type"] for item in manager_by_id.values()
            },
            {Manager.ROLE_GENERAL_MANAGER},
        )
        self.assertEqual(
            manager_count.data["unread_count"],
            sum(not item["is_read"] for item in manager_by_id.values()),
        )
        self.assertEqual(manager_count.data["unread_count"], 7)
        self.assertNotIn(self.null_recipient_notification.id, manager_by_id)

        detail = self.client.get(
            reverse(
                "notification-detail",
                args=[self.deleted_source_notification.id],
            )
        )
        self.assertEqual(detail.status_code, 200)
        self.assertEqual(
            detail.data["recipient_type"],
            Manager.ROLE_GENERAL_MANAGER,
        )
        self.assertFalse(detail.data["is_read"])

        self._authenticate_http(self.rep_user)
        representative_list = self.client.get(reverse("notification-list"))
        representative_count = self.client.get(
            reverse("notification-unread-count")
        )
        self.assertEqual(representative_list.status_code, 200)
        self.assertEqual(representative_count.status_code, 200)
        representative_items = representative_list.data
        self.assertEqual(
            {item["id"] for item in representative_items},
            {
                notification.id
                for notification in self.representative_notifications.values()
            },
        )
        self.assertEqual(
            {item["recipient_type"] for item in representative_items},
            {"representative"},
        )
        self.assertEqual(representative_count.data["unread_count"], 7)
        representative_detail = self.client.get(
            reverse(
                "notification-detail",
                args=[
                    self.representative_notifications[
                        Notification.TYPE_BIRTHDAY
                    ].id
                ],
            )
        )
        self.assertEqual(representative_detail.status_code, 200)
        self.assertEqual(
            representative_detail.data["recipient_type"],
            "representative",
        )

        self._authenticate_http(self.product_manager_user)
        product_manager_list = self.client.get(reverse("notification-list"))
        product_manager_count = self.client.get(
            reverse("notification-unread-count")
        )
        self.assertEqual(product_manager_list.status_code, 200)
        self.assertEqual(product_manager_count.status_code, 200)
        product_manager_items = product_manager_list.data
        self.assertEqual(
            {item["id"] for item in product_manager_items},
            {
                notification.id
                for notification in self.product_manager_notifications.values()
            },
        )
        self.assertEqual(
            {item["recipient_type"] for item in product_manager_items},
            {"product_manager"},
        )
        self.assertEqual(
            product_manager_count.data["unread_count"],
            sum(not item["is_read"] for item in product_manager_items),
        )
        product_manager_detail = self.client.get(
            reverse(
                "notification-detail",
                args=[
                    self.product_manager_notifications[
                        Notification.TYPE_BIRTHDAY
                    ].id
                ],
            )
        )
        self.assertEqual(product_manager_detail.status_code, 200)
        self.assertEqual(
            product_manager_detail.data["recipient_type"],
            "product_manager",
        )

    def _authenticate_http(self, user):
        token, _created = Token.objects.get_or_create(user=user)
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {token.key}")
