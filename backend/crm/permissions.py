from django.db.models import Q
from rest_framework.permissions import BasePermission, SAFE_METHODS

def get_user_role(user):
    if not user or not user.is_authenticated:
        return None

    if user.is_superuser:
        return "general_manager"

    if hasattr(user, "manager_profile"):
        return user.manager_profile.role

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
    conditions = Q()
    for path in representative_paths:
        conditions |= manager_scope_q(user, path)
    return queryset.filter(conditions).distinct()


def scope_manager_representatives(queryset, user):
    manager = getattr(user, "manager_profile", None)
    if manager is None:
        return queryset.none()
    governorates = manager.governorate_scopes.values_list("governorate", flat=True)
    return queryset.filter(
        Q(manager=manager) | Q(governorate__in=governorates)
    ).distinct()


def manager_can_access_representative(user, representative):
    manager = getattr(user, "manager_profile", None)
    if manager is None or representative is None:
        return False
    if representative.manager_id == manager.id:
        return True
    return manager.governorate_scopes.filter(
        governorate=representative.governorate,
    ).exists()


def scope_notification_queryset(queryset, user):
    role = get_user_role(user)

    if role in ["general_manager", "manager"]:
        if not hasattr(user, "manager_profile"):
            return queryset.none()
        return queryset.filter(manager=user.manager_profile)

    if role == "representative":
        return queryset.filter(representative__user=user)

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

        if role in ["manager", "representative"]:
            return request.method in SAFE_METHODS

        return False

    def has_object_permission(self, request, view, obj):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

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
            ]

        return role == "general_manager"


class DoctorAccessPermission(BasePermission):
    message = "You do not have permission to perform this action."

    def has_permission(self, request, view):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

        if role == "manager":
            return request.method in SAFE_METHODS or request.method in ["PUT", "PATCH"]

        if role == "representative":
            return request.method in SAFE_METHODS or request.method in ["POST", "PATCH"]

        return False

    def has_object_permission(self, request, view, obj):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

        if role == "manager":
            return (
                (request.method in SAFE_METHODS or request.method in ["PUT", "PATCH"])
                and obj.representative is not None
                and manager_can_access_representative(request.user, obj.representative)
            )

        if role == "representative":
            return (
                (request.method in SAFE_METHODS or request.method == "PATCH")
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

        if role == "manager":
            return request.method in SAFE_METHODS or request.method in ["PUT", "PATCH"]

        if role == "representative":
            return request.method in SAFE_METHODS or request.method in ["POST", "PATCH"]

        return False

    def has_object_permission(self, request, view, obj):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

        if role == "manager":
            return (
                (request.method in SAFE_METHODS or request.method in ["PUT", "PATCH"])
                and obj.representative is not None
                and manager_can_access_representative(request.user, obj.representative)
            )

        if role == "representative":
            return (
                (request.method in SAFE_METHODS or request.method == "PATCH")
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
        if role == "representative":
            return True
        return False

    def has_object_permission(self, request, view, obj):
        role = get_user_role(request.user)

        if role == "general_manager":
            return True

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
        ]

    def has_object_permission(self, request, view, obj):
        role = get_user_role(request.user)

        if role in ["general_manager", "manager"]:
            return (
                hasattr(request.user, "manager_profile")
                and obj.manager_id == request.user.manager_profile.id
            )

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
        ]
