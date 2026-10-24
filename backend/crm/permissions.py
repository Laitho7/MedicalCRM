from django.db.models import Q
from rest_framework.permissions import BasePermission, SAFE_METHODS

from .models import GOVERNORATE_CHOICES

def get_user_role(user):
    if not user or not user.is_authenticated:
        return None

    if user.is_superuser:
        return "general_manager"

    if hasattr(user, "manager_profile"):
        return user.manager_profile.role

    if hasattr(user, "product_manager_profile"):
        return "product_manager"

    if hasattr(user, "representative_profile"):
        return "representative"

    return None


def manager_scope_q(user, representative_path="representative"):
    manager = getattr(user, "manager_profile", None)
    if manager is None:
        return Q(pk__in=[])
    governorates = manager.governorate_scopes.values_list("governorate", flat=True)
    return (
        Q(**{f"{representative_path}__manager": manager})
        | Q(**{f"{representative_path}__governorate__in": governorates})
    )


def scope_manager_queryset(queryset, user, representative_paths=("representative",)):
    if get_user_role(user) == "report_monitor":
        return queryset
    conditions = Q()
    for path in representative_paths:
        conditions |= manager_scope_q(user, path)
    return queryset.filter(conditions).distinct()


def scope_manager_representatives(queryset, user):
    if get_user_role(user) == "report_monitor":
        return queryset
    manager = getattr(user, "manager_profile", None)
    if manager is None:
        return queryset.none()
    governorates = manager.governorate_scopes.values_list("governorate", flat=True)
    return queryset.filter(
        Q(manager=manager) | Q(governorate__in=governorates)
    ).distinct()


def manager_can_access_representative(user, representative):
    if get_user_role(user) == "report_monitor":
        return representative is not None
    manager = getattr(user, "manager_profile", None)
    if manager is None or representative is None:
        return False
    if representative.manager_id == manager.id:
        return True
    return manager.governorate_scopes.filter(
        governorate=representative.governorate,
    ).exists()


def allowed_governorates(user):
    role = get_user_role(user)
    if role == "general_manager":
        return {value for value, _ in GOVERNORATE_CHOICES}
    if role == "representative":
        governorate = user.representative_profile.governorate
        return {governorate} if governorate else set()
    if role == "manager":
        manager = user.manager_profile
        values = set(manager.governorate_scopes.values_list("governorate", flat=True))
        values.update(
            manager.representatives.exclude(governorate__isnull=True).values_list(
                "governorate", flat=True
            )
        )
        return {value for value in values if value}
    if role == "report_monitor":
        return {value for value, _ in GOVERNORATE_CHOICES}
    return set()


def area_in_user_scope(user, area):
    return area is not None and (
        area.governorate is None or area.governorate in allowed_governorates(user)
    )


def scope_notification_queryset(queryset, user):
    role = get_user_role(user)

    if role in ["general_manager", "manager"]:
        if not hasattr(user, "manager_profile"):
            return queryset.none()
        return queryset.filter(manager=user.manager_profile)

    if role == "representative":
        return queryset.filter(representative__user=user)

    if role == "product_manager":
        return queryset.filter(product_manager__user=user)

    return queryset.none()


class IsGeneralManager(BasePermission):
    message = "Only the general manager can perform this action."

    def has_permission(self, request, view):
        return get_user_role(request.user) == "general_manager"


class IsManagerOrGeneralManager(BasePermission):
    message = (
        "Only managers and the general manager "
        "can access this resource."
    )

    def has_permission(self, request, view):
        return get_user_role(request.user) in [
            "manager",
            "general_manager",
        ]


class RepresentativeAccessPermission(BasePermission):
    message = "You do not have permission to perform this action."

    def has_permission(self, request, view):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

        if role in ["manager", "representative", "report_monitor"]:
            return request.method in SAFE_METHODS

        return False

    def has_object_permission(self, request, view, obj):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

        if role == "report_monitor":
            return request.method in SAFE_METHODS

        if role == "manager":
            return (
                request.method in SAFE_METHODS
                and manager_can_access_representative(request.user, obj)
            )

        if role == "representative":
            return (
                request.method in SAFE_METHODS
                and obj.user_id == request.user.id
            )

        return False


class GeneralManagerWritePermission(BasePermission):
    message = "Only the general manager can modify this resource."

    def has_permission(self, request, view):
        role = get_user_role(request.user)

        if request.method in SAFE_METHODS:
            return role in [
                "manager",
                "general_manager",
                "representative",
                "report_monitor",
            ]

        return role == "general_manager"


class AreaAccessPermission(BasePermission):
    message = "You do not have permission to access this area."

    def has_permission(self, request, view):
        return get_user_role(request.user) in {"representative", "manager", "general_manager", "report_monitor"}

    def has_object_permission(self, request, view, obj):
        return get_user_role(request.user) == "general_manager" or area_in_user_scope(request.user, obj)


class DoctorAccessPermission(BasePermission):
    message = "You do not have permission to perform this action."

    def has_permission(self, request, view):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

        if role == "report_monitor":
            return request.method in SAFE_METHODS

        if role == "manager":
            return request.method in SAFE_METHODS or request.method in ["PUT", "PATCH", "DELETE"]

        if role == "representative":
            return request.method in SAFE_METHODS or request.method in ["POST", "PATCH", "DELETE"]

        return False

    def has_object_permission(self, request, view, obj):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

        if role == "report_monitor":
            return request.method in SAFE_METHODS

        if role == "manager":
            return (
                (request.method in SAFE_METHODS or request.method in ["PUT", "PATCH", "DELETE"])
                and obj.representative is not None
                and manager_can_access_representative(request.user, obj.representative)
            )

        if role == "representative":
            return (
                (request.method in SAFE_METHODS or request.method in ["PATCH", "DELETE"])
                and obj.representative is not None
                and obj.representative.user_id == request.user.id
            )

        return False


class PharmacyAccessPermission(BasePermission):
    message = "You do not have permission to perform this action."

    def has_permission(self, request, view):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

        if role == "report_monitor":
            return request.method in SAFE_METHODS

        if role == "manager":
            return request.method in SAFE_METHODS or request.method in ["PUT", "PATCH", "DELETE"]

        if role == "representative":
            return request.method in SAFE_METHODS or request.method in ["POST", "PATCH", "DELETE"]

        return False

    def has_object_permission(self, request, view, obj):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

        if role == "report_monitor":
            return request.method in SAFE_METHODS

        if role == "manager":
            return (
                (request.method in SAFE_METHODS or request.method in ["PUT", "PATCH", "DELETE"])
                and obj.representative is not None
                and manager_can_access_representative(request.user, obj.representative)
            )

        if role == "representative":
            return (
                (request.method in SAFE_METHODS or request.method in ["PATCH", "DELETE"])
                and obj.representative is not None
                and obj.representative.user_id == request.user.id
            )

        return False


class VisitReportAccessPermission(BasePermission):
    message = "You do not have permission to access this report."

    def has_permission(self, request, view):
        role = get_user_role(request.user)

        if role == "manager":
            return request.method in SAFE_METHODS or request.method == "DELETE"
        if role == "general_manager":
            return True

        if role == "report_monitor":
            return request.method in SAFE_METHODS
        if role == "representative":
            return True
        return False

    def has_object_permission(self, request, view, obj):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

        if role == "report_monitor":
            return request.method in SAFE_METHODS

        if role == "report_monitor":
            return request.method in SAFE_METHODS

        if role == "manager":
            return (
                (request.method in SAFE_METHODS or request.method == "DELETE")
                and obj.representative is not None
                and manager_can_access_representative(request.user, obj.representative)
            )

        if role == "representative":
            return (
                obj.representative is not None
                and obj.representative.user_id == request.user.id
                and (
                    request.method in SAFE_METHODS
                    or request.method == "PATCH"
                    or (request.method == "DELETE" and obj.is_draft)
                )
            )

        return False


class GiftAccessPermission(BasePermission):
    message = "You do not have permission to access this gift."

    def has_permission(self, request, view):
        role = get_user_role(request.user)

        if role == "manager":
            return request.method in SAFE_METHODS

        return role in ["general_manager", "representative"]

    def has_object_permission(self, request, view, obj):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

        if role == "report_monitor":
            return request.method in SAFE_METHODS

        if role == "manager":
            return (
                request.method in SAFE_METHODS
                and obj.representative is not None
                and manager_can_access_representative(request.user, obj.representative)
            )

        if role == "representative":
            return (
                obj.representative is not None
                and obj.representative.user_id == request.user.id
            )

        return False


class CustomerEventAccessPermission(BasePermission):
    message = "You do not have permission to access this event."

    def has_permission(self, request, view):
        role = get_user_role(request.user)

        if role == "manager":
            return request.method in SAFE_METHODS

        return role in ["general_manager", "representative"]

    def has_object_permission(self, request, view, obj):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

        if role == "report_monitor":
            return request.method in SAFE_METHODS

        if role == "manager":
            return (
                request.method in SAFE_METHODS
                and obj.representative is not None
                and manager_can_access_representative(request.user, obj.representative)
            )

        if role == "representative":
            return (
                obj.representative is not None
                and obj.representative.user_id == request.user.id
            )

        return False


class RepresentativeLeaveAccessPermission(BasePermission):
    message = "You do not have permission to access this leave request."

    def has_permission(self, request, view):
        role = get_user_role(request.user)

        if role == "manager":
            return request.method in SAFE_METHODS
        return role in ["general_manager", "representative"]

    def has_object_permission(self, request, view, obj):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

        if role == "manager":
            return (
                request.method in SAFE_METHODS
                and manager_can_access_representative(request.user, obj.representative)
            )

        if role == "representative":
            if obj.representative.user_id != request.user.id:
                return False

            return True

        return False


class NotificationAccessPermission(BasePermission):
    message = "You do not have permission to access this notification."

    def has_permission(self, request, view):
        role = get_user_role(request.user)

        return role in [
            "general_manager",
            "manager",
            "representative",
            "product_manager",
        ]

    def has_object_permission(self, request, view, obj):
        role = get_user_role(request.user)

        if role in ["general_manager", "manager"]:
            return (
                hasattr(request.user, "manager_profile")
                and obj.manager_id == request.user.manager_profile.id
            )

        if role == "product_manager":
            return obj.product_manager_id == request.user.product_manager_profile.id

        if role == "representative":
            return (
                obj.representative is not None
                and obj.representative.user_id
                == request.user.id
            )

        return False


class DashboardAccessPermission(BasePermission):
    message = "You do not have permission to access the dashboard."

    def has_permission(self, request, view):
        role = get_user_role(request.user)

        return role in [
            "general_manager",
            "manager",
            "representative",
            "report_monitor",
        ]
