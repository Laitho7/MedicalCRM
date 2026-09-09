from django.contrib import admin

from .models import (
    Area,
    CustomerEvent,
    Doctor,
    Gift,
    Manager,
    Notification,
    Pharmacy,
    PushDevice,
    Representative,
    RepresentativeLeave,
    VisitReport,
)


@admin.register(PushDevice)
class PushDeviceAdmin(admin.ModelAdmin):
    list_display = ("id", "user", "platform", "is_active", "last_seen_at")
    list_filter = ("platform", "is_active")
    search_fields = ("user__username",)
    readonly_fields = (
        "firebase_installation_id",
        "fcm_registration_token",
        "created_at",
        "updated_at",
        "last_seen_at",
    )


@admin.register(Area)
class AreaAdmin(admin.ModelAdmin):
    list_display = ("id", "name")
    search_fields = ("name",)


@admin.register(Manager)
class ManagerAdmin(admin.ModelAdmin):
    list_display = (
        "id",
        "user",
        "role",
        "phone",
        "is_active",
    )

    list_filter = (
        "role",
        "is_active",
    )

    search_fields = (
        "user__username",
        "user__first_name",
        "user__last_name",
        "phone",
    )


@admin.register(Representative)
class RepresentativeAdmin(admin.ModelAdmin):
    list_display = (
        "id",
        "user",
        "manager",
        "area",
        "phone",
        "is_active",
    )

    list_filter = (
        "is_active",
        "manager",
        "area",
    )

    search_fields = (
        "user__username",
        "user__first_name",
        "user__last_name",
        "phone",
    )


@admin.register(Doctor)
class DoctorAdmin(admin.ModelAdmin):
    list_display = (
        "id",
        "name",
        "representative",
        "rating",
        "area",
        "is_supportive",
    )

    list_filter = (
        "rating",
        "is_supportive",
        "interested_in_social_media",
        "area",
        "representative",
    )

    search_fields = (
        "name",
        "nearest_pharmacy__name",
        "not_supportive_reason",
    )


@admin.register(Pharmacy)
class PharmacyAdmin(admin.ModelAdmin):
    list_display = (
        "id",
        "name",
        "pharmacist_name",
        "representative",
        "rating",
        "area",
        "is_supportive",
    )

    list_filter = (
        "rating",
        "is_supportive",
        "interested_in_social_media",
        "area",
        "representative",
    )

    search_fields = (
        "name",
        "pharmacist_name",
        "phone",
        "not_supportive_reason",
    )


@admin.register(VisitReport)
class VisitReportAdmin(admin.ModelAdmin):
    list_display = (
        "id",
        "customer_name",
        "representative",
        "visit_date",
        "is_draft",
    )

    list_filter = (
        "is_draft",
        "visit_date",
        "representative",
    )

    search_fields = (
        "doctor__name",
        "pharmacy__name",
        "report",
    )

    date_hierarchy = "visit_date"

    @admin.display(description="Customer")
    def customer_name(self, obj):
        if obj.doctor:
            return obj.doctor.name

        if obj.pharmacy:
            return obj.pharmacy.name

        return "-"


@admin.register(Gift)
class GiftAdmin(admin.ModelAdmin):
    list_display = (
        "id",
        "gift_type",
        "customer_name",
        "representative",
        "gift_date",
        "recurrence_frequency",
        "delivered",
    )

    list_filter = (
        "delivered",
        "is_periodic",
        "recurrence_frequency",
        "gift_date",
        "representative",
    )

    search_fields = (
        "gift_type",
        "doctor__name",
        "pharmacy__name",
        "notes",
    )

    date_hierarchy = "gift_date"

    @admin.display(description="Customer")
    def customer_name(self, obj):
        if obj.doctor:
            return obj.doctor.name

        if obj.pharmacy:
            return obj.pharmacy.name

        return "-"


@admin.register(CustomerEvent)
class CustomerEventAdmin(admin.ModelAdmin):
    list_display = (
        "id",
        "title",
        "customer_name",
        "event_type",
        "event_date",
        "representative",
        "notify_manager",
    )

    list_filter = (
        "event_type",
        "repeats_annually",
        "notify_manager",
        "event_date",
        "representative",
    )

    search_fields = (
        "title",
        "doctor__name",
        "pharmacy__name",
        "notes",
    )

    date_hierarchy = "event_date"

    @admin.display(description="Customer")
    def customer_name(self, obj):
        if obj.doctor:
            return obj.doctor.name

        if obj.pharmacy:
            return obj.pharmacy.name

        return "-"


@admin.register(RepresentativeLeave)
class RepresentativeLeaveAdmin(admin.ModelAdmin):
    list_display = (
        "id",
        "representative",
        "start_date",
        "end_date",
    )

    list_filter = (
        "start_date",
        "end_date",
        "representative",
    )

    search_fields = (
        "representative__user__username",
        "representative__user__first_name",
        "representative__user__last_name",
        "reason",
    )


@admin.register(Notification)
class NotificationAdmin(admin.ModelAdmin):
    list_display = (
        "id",
        "title",
        "notification_type",
        "representative",
        "manager",
        "event_date",
        "is_read",
        "created_at",
    )

    list_filter = (
        "notification_type",
        "is_read",
        "event_date",
        "created_at",
    )

    search_fields = (
        "title",
        "message",
        "representative__user__username",
        "manager__user__username",
    )
