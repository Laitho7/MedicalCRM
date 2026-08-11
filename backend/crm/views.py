from django.contrib.auth import authenticate
from rest_framework import filters, generics, status
from rest_framework.authtoken.models import Token
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView
from django.utils import timezone
from datetime import timedelta
from rest_framework.response import Response
from rest_framework.views import APIView
from django.shortcuts import get_object_or_404
from django.db.models import Count, Q

from .models import (
    Area,
    CustomerEvent,
    Doctor,
    Gift,
    Manager,
    Notification,
    Pharmacy,
    Representative,
    RepresentativeLeave,
    VisitReport,
)
from .permissions import (
    CustomerEventAccessPermission,
    DashboardAccessPermission,
    DoctorAccessPermission,
    GeneralManagerWritePermission,
    GiftAccessPermission,
    IsGeneralManager,
    NotificationAccessPermission,
    PharmacyAccessPermission,
    RepresentativeAccessPermission,
    RepresentativeLeaveAccessPermission,
    VisitReportAccessPermission,
    get_user_role,
)
from .serializers import (
    AreaSerializer,
    CustomerEventSerializer,
    DoctorSerializer,
    GiftSerializer,
    ManagerSerializer,
    NotificationSerializer,
    PharmacySerializer,
    RepresentativeLeaveSerializer,
    RepresentativeSerializer,
    UserSerializer,
    VisitReportSerializer,
)
from .services import (
    create_notification_if_missing,
    generate_due_notifications,
)


class LoginView(APIView):
    permission_classes = [AllowAny]
    authentication_classes = []

    def post(self, request):
        username = request.data.get("username", "").strip()
        password = request.data.get("password", "")

        if not username or not password:
            return Response(
                {
                    "success": False,
                    "message": "Username and password are required.",
                },
                status=status.HTTP_400_BAD_REQUEST,
            )

        user = authenticate(
            request=request,
            username=username,
            password=password,
        )

        if user is None:
            return Response(
                {
                    "success": False,
                    "message": "Invalid username or password.",
                },
                status=status.HTTP_401_UNAUTHORIZED,
            )

        if not user.is_active:
            return Response(
                {
                    "success": False,
                    "message": "This account is disabled.",
                },
                status=status.HTTP_403_FORBIDDEN,
            )

        if hasattr(user, "manager_profile"):
            if not user.manager_profile.is_active:
                return Response(
                    {
                        "success": False,
                        "message": "This manager account is disabled.",
                    },
                    status=status.HTTP_403_FORBIDDEN,
                )

        if hasattr(user, "representative_profile"):
            if not user.representative_profile.is_active:
                return Response(
                    {
                        "success": False,
                        "message": "This representative account is disabled.",
                    },
                    status=status.HTTP_403_FORBIDDEN,
                )

        valid_role = (
            hasattr(user, "manager_profile")
            or hasattr(user, "representative_profile")
            or user.is_superuser
        )

        if not valid_role:
            return Response(
                {
                    "success": False,
                    "message": "This account does not have a CRM role.",
                },
                status=status.HTTP_403_FORBIDDEN,
            )

        token, _ = Token.objects.get_or_create(user=user)

        return Response(
            {
                "success": True,
                "message": "Login successful.",
                "token": token.key,
                "user": UserSerializer(user).data,
            },
            status=status.HTTP_200_OK,
        )


class LogoutView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        Token.objects.filter(user=request.user).delete()

        return Response(
            {
                "success": True,
                "message": "Logout successful.",
            },
            status=status.HTTP_200_OK,
        )


class CurrentUserView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        return Response(
            {
                "success": True,
                "user": UserSerializer(request.user).data,
            },
            status=status.HTTP_200_OK,
        )


class RepresentativeListCreateView(generics.ListCreateAPIView):
    serializer_class = RepresentativeSerializer
    permission_classes = [RepresentativeAccessPermission]
    filter_backends = [
        filters.SearchFilter,
        filters.OrderingFilter,
    ]

    search_fields = [
        "user__username",
        "user__first_name",
        "user__last_name",
        "user__email",
        "phone",
        "area__name",
        "manager__user__username",
        "manager__user__first_name",
        "manager__user__last_name",
    ]

    ordering_fields = [
        "id",
        "user__username",
        "user__first_name",
        "user__last_name",
        "is_active",
    ]

    ordering = [
        "user__first_name",
        "user__username",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = Representative.objects.select_related(
            "user",
            "manager",
            "manager__user",
            "area",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                user=user,
            )

        return queryset.none()


class RepresentativeDetailView(
    generics.RetrieveUpdateDestroyAPIView
):
    serializer_class = RepresentativeSerializer
    permission_classes = [RepresentativeAccessPermission]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = Representative.objects.select_related(
            "user",
            "manager",
            "manager__user",
            "area",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                user=user,
            )

        return queryset.none()

    def perform_destroy(self, instance):
        user = instance.user
        instance.delete()
        user.delete()


class AreaListCreateView(generics.ListCreateAPIView):
    queryset = Area.objects.all().order_by("name")
    serializer_class = AreaSerializer
    permission_classes = [GeneralManagerWritePermission]

    filter_backends = [
        filters.SearchFilter,
        filters.OrderingFilter,
    ]

    search_fields = [
        "name",
    ]

    ordering_fields = [
        "id",
        "name",
    ]

    ordering = [
        "name",
    ]


class AreaDetailView(generics.RetrieveUpdateDestroyAPIView):
    queryset = Area.objects.all()
    serializer_class = AreaSerializer
    permission_classes = [GeneralManagerWritePermission]


class ManagerListCreateView(generics.ListCreateAPIView):
    serializer_class = ManagerSerializer
    permission_classes = [IsGeneralManager]

    filter_backends = [
        filters.SearchFilter,
        filters.OrderingFilter,
    ]

    search_fields = [
        "user__username",
        "user__first_name",
        "user__last_name",
        "user__email",
        "phone",
        "role",
    ]

    ordering_fields = [
        "id",
        "user__username",
        "user__first_name",
        "user__last_name",
        "role",
        "is_active",
    ]

    ordering = [
        "user__first_name",
        "user__username",
    ]

    def get_queryset(self):
        return Manager.objects.select_related("user")


class ManagerDetailView(generics.RetrieveUpdateDestroyAPIView):
    serializer_class = ManagerSerializer
    permission_classes = [IsGeneralManager]

    def get_queryset(self):
        return Manager.objects.select_related("user")

    def perform_destroy(self, instance):
        user = instance.user
        instance.delete()
        user.delete()

class DoctorListCreateView(generics.ListCreateAPIView):
    serializer_class = DoctorSerializer
    permission_classes = [DoctorAccessPermission]

    filter_backends = [
        filters.SearchFilter,
        filters.OrderingFilter,
    ]

    search_fields = [
        "name",
        "area__name",
        "nearest_pharmacy",
        "not_supportive_reason",
        "representative__user__username",
        "representative__user__first_name",
        "representative__user__last_name",
    ]

    ordering_fields = [
        "id",
        "name",
        "rating",
        "is_supportive",
    ]

    ordering = [
        "name",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = Doctor.objects.select_related(
            "representative",
            "representative__user",
            "representative__manager",
            "area",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()


class DoctorDetailView(generics.RetrieveUpdateDestroyAPIView):
    serializer_class = DoctorSerializer
    permission_classes = [DoctorAccessPermission]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = Doctor.objects.select_related(
            "representative",
            "representative__user",
            "representative__manager",
            "area",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()     

class PharmacyListCreateView(generics.ListCreateAPIView):
    serializer_class = PharmacySerializer
    permission_classes = [PharmacyAccessPermission]

    filter_backends = [
        filters.SearchFilter,
        filters.OrderingFilter,
    ]

    search_fields = [
        "name",
        "pharmacist_name",
        "phone",
        "area__name",
        "not_supportive_reason",
        "representative__user__username",
        "representative__user__first_name",
        "representative__user__last_name",
    ]

    ordering_fields = [
        "id",
        "name",
        "pharmacist_name",
        "rating",
        "is_supportive",
    ]

    ordering = [
        "name",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = Pharmacy.objects.select_related(
            "representative",
            "representative__user",
            "representative__manager",
            "area",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()


class PharmacyDetailView(
    generics.RetrieveUpdateDestroyAPIView
):
    serializer_class = PharmacySerializer
    permission_classes = [PharmacyAccessPermission]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = Pharmacy.objects.select_related(
            "representative",
            "representative__user",
            "representative__manager",
            "area",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()      

class VisitReportListCreateView(generics.ListCreateAPIView):
    serializer_class = VisitReportSerializer
    permission_classes = [VisitReportAccessPermission]

    filter_backends = [
        filters.SearchFilter,
        filters.OrderingFilter,
    ]

    search_fields = [
        "report",
        "notes",
        "doctor__name",
        "pharmacy__name",
        "representative__user__username",
        "representative__user__first_name",
        "representative__user__last_name",
    ]

    ordering_fields = [
        "id",
        "visit_date",
        "visit_rating",
        "is_draft",
        "created_at",
        "updated_at",
    ]

    ordering = [
        "-visit_date",
        "-created_at",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = VisitReport.objects.select_related(
            "doctor",
            "pharmacy",
            "representative",
            "representative__user",
            "representative__manager",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()


class VisitReportDetailView(
    generics.RetrieveUpdateDestroyAPIView
):
    serializer_class = VisitReportSerializer
    permission_classes = [VisitReportAccessPermission]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = VisitReport.objects.select_related(
            "doctor",
            "pharmacy",
            "representative",
            "representative__user",
            "representative__manager",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()

class DraftReportListView(generics.ListAPIView):
    serializer_class = VisitReportSerializer
    permission_classes = [VisitReportAccessPermission]

    filter_backends = [
        filters.SearchFilter,
        filters.OrderingFilter,
    ]

    search_fields = [
        "report",
        "doctor__name",
        "pharmacy__name",
    ]

    ordering = [
        "-updated_at",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = VisitReport.objects.filter(
            is_draft=True,
        ).select_related(
            "doctor",
            "pharmacy",
            "representative",
            "representative__user",
            "representative__manager",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()         

class GiftListCreateView(generics.ListCreateAPIView):
    serializer_class = GiftSerializer
    permission_classes = [GiftAccessPermission]

    filter_backends = [
        filters.SearchFilter,
        filters.OrderingFilter,
    ]

    search_fields = [
        "gift_type",
        "notes",
        "doctor__name",
        "pharmacy__name",
        "representative__user__username",
        "representative__user__first_name",
        "representative__user__last_name",
    ]

    ordering_fields = [
        "id",
        "gift_date",
        "next_reminder_date",
        "delivered",
        "is_periodic",
        "created_at",
        "updated_at",
    ]

    ordering = [
        "-gift_date",
        "-created_at",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = Gift.objects.select_related(
            "doctor",
            "pharmacy",
            "representative",
            "representative__user",
            "representative__manager",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()


class GiftDetailView(
    generics.RetrieveUpdateDestroyAPIView
):
    serializer_class = GiftSerializer
    permission_classes = [GiftAccessPermission]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = Gift.objects.select_related(
            "doctor",
            "pharmacy",
            "representative",
            "representative__user",
            "representative__manager",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()    

class DueGiftReminderListView(generics.ListAPIView):
    serializer_class = GiftSerializer
    permission_classes = [GiftAccessPermission]

    filter_backends = [
        filters.SearchFilter,
        filters.OrderingFilter,
    ]

    search_fields = [
        "gift_type",
        "doctor__name",
        "pharmacy__name",
    ]

    ordering = [
        "next_reminder_date",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        today = timezone.localdate()

        queryset = Gift.objects.filter(
            is_periodic=True,
            next_reminder_date__isnull=False,
            next_reminder_date__lte=today,
        ).select_related(
            "doctor",
            "pharmacy",
            "representative",
            "representative__user",
            "representative__manager",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()    

class CustomerEventListCreateView(
    generics.ListCreateAPIView
):
    serializer_class = CustomerEventSerializer
    permission_classes = [CustomerEventAccessPermission]

    filter_backends = [
        filters.SearchFilter,
        filters.OrderingFilter,
    ]

    search_fields = [
        "title",
        "notes",
        "doctor__name",
        "pharmacy__name",
        "representative__user__username",
        "representative__user__first_name",
        "representative__user__last_name",
    ]

    ordering_fields = [
        "id",
        "event_date",
        "event_type",
        "repeats_annually",
        "created_at",
        "updated_at",
    ]

    ordering = [
        "event_date",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = CustomerEvent.objects.select_related(
            "doctor",
            "pharmacy",
            "representative",
            "representative__user",
            "representative__manager",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()


class CustomerEventDetailView(
    generics.RetrieveUpdateDestroyAPIView
):
    serializer_class = CustomerEventSerializer
    permission_classes = [CustomerEventAccessPermission]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = CustomerEvent.objects.select_related(
            "doctor",
            "pharmacy",
            "representative",
            "representative__user",
            "representative__manager",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()

class UpcomingCustomerEventListView(generics.ListAPIView):
    serializer_class = CustomerEventSerializer
    permission_classes = [CustomerEventAccessPermission]

    ordering = [
        "event_date",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        today = timezone.localdate()
        end_date = today + timedelta(days=30)

        queryset = CustomerEvent.objects.filter(
            event_date__gte=today,
            event_date__lte=end_date,
        ).select_related(
            "doctor",
            "pharmacy",
            "representative",
            "representative__user",
            "representative__manager",
        ).order_by(
            "event_date",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()

class TodayCustomerEventListView(generics.ListAPIView):
    serializer_class = CustomerEventSerializer
    permission_classes = [CustomerEventAccessPermission]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        today = timezone.localdate()

        queryset = CustomerEvent.objects.filter(
            event_date=today,
        ).select_related(
            "doctor",
            "pharmacy",
            "representative",
            "representative__user",
            "representative__manager",
        ).order_by(
            "title",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()            

class RepresentativeLeaveListCreateView(
    generics.ListCreateAPIView
):
    serializer_class = RepresentativeLeaveSerializer
    permission_classes = [
        RepresentativeLeaveAccessPermission,
    ]

    filter_backends = [
        filters.SearchFilter,
        filters.OrderingFilter,
    ]

    search_fields = [
        "reason",
        "manager_notes",
        "representative__user__username",
        "representative__user__first_name",
        "representative__user__last_name",
    ]

    ordering_fields = [
        "id",
        "start_date",
        "end_date",
        "status",
        "created_at",
        "updated_at",
    ]

    ordering = [
        "-created_at",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = RepresentativeLeave.objects.select_related(
            "representative",
            "representative__user",
            "representative__manager",
        )

        status_value = self.request.query_params.get("status")

        if status_value:
            queryset = queryset.filter(status=status_value)

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()

class RepresentativeLeaveDetailView(
    generics.RetrieveUpdateDestroyAPIView
):
    serializer_class = RepresentativeLeaveSerializer
    permission_classes = [
        RepresentativeLeaveAccessPermission,
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = RepresentativeLeave.objects.select_related(
            "representative",
            "representative__user",
            "representative__manager",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()       

class RepresentativeLeaveReviewView(APIView):
    permission_classes = [
        RepresentativeLeaveAccessPermission,
    ]

    def patch(self, request, pk):
        role = get_user_role(request.user)

        queryset = RepresentativeLeave.objects.select_related(
            "representative",
            "representative__user",
            "representative__manager",
            "representative__manager__user",
        )

        if role == "general_manager":
            leave_request = get_object_or_404(
                queryset,
                pk=pk,
            )

        elif role == "manager":
            leave_request = get_object_or_404(
                queryset,
                pk=pk,
                representative__manager=request.user.manager_profile,
            )

        else:
            return Response(
                {
                    "detail": (
                        "Only managers and the general manager "
                        "can review leave requests."
                    )
                },
                status=status.HTTP_403_FORBIDDEN,
            )

        self.check_object_permissions(
            request,
            leave_request,
        )

        requested_status = request.data.get("status")

        allowed_statuses = [
            RepresentativeLeave.STATUS_APPROVED,
            RepresentativeLeave.STATUS_REJECTED,
        ]

        if requested_status not in allowed_statuses:
            return Response(
                {
                    "status": (
                        "Status must be either approved or rejected."
                    )
                },
                status=status.HTTP_400_BAD_REQUEST,
            )

        if (
            leave_request.status
            != RepresentativeLeave.STATUS_PENDING
        ):
            return Response(
                {
                    "detail": (
                        "This leave request has already been reviewed."
                    )
                },
                status=status.HTTP_400_BAD_REQUEST,
            )

        leave_request.status = requested_status
        leave_request.manager_notes = request.data.get(
            "manager_notes",
            leave_request.manager_notes,
        )

        leave_request.save(
            update_fields=[
                "status",
                "manager_notes",
                "updated_at",
            ]
        )

        # Create leave review notifications
        representative = leave_request.representative
        manager = representative.manager

        representative_name = (
            representative.user.get_full_name()
            or representative.user.username
        )

        if (
            requested_status
            == RepresentativeLeave.STATUS_APPROVED
        ):
            notification_title = "Leave request approved"

            notification_message = (
                f"Your leave request from "
                f"{leave_request.start_date} to "
                f"{leave_request.end_date} was approved."
            )

        else:
            notification_title = "Leave request rejected"

            notification_message = (
                f"Your leave request from "
                f"{leave_request.start_date} to "
                f"{leave_request.end_date} was rejected."
            )

        create_notification_if_missing(
            representative=representative,
            notification_type=Notification.TYPE_LEAVE,
            title=notification_title,
            message=notification_message,
            event_date=leave_request.start_date,
        )

        if manager:
            create_notification_if_missing(
                manager=manager,
                notification_type=Notification.TYPE_LEAVE,
                title=notification_title,
                message=(
                    f"{notification_title} for "
                    f"{representative_name}."
                ),
                event_date=leave_request.start_date,
            )

        serializer = RepresentativeLeaveSerializer(
            leave_request,
            context={
                "request": request,
            },
        )

        return Response(
            serializer.data,
            status=status.HTTP_200_OK,
        )


class NotificationListView(generics.ListAPIView):
    serializer_class = NotificationSerializer
    permission_classes = [NotificationAccessPermission]

    filter_backends = [
        filters.SearchFilter,
        filters.OrderingFilter,
    ]

    search_fields = [
        "title",
        "message",
        "notification_type",
    ]

    ordering_fields = [
        "id",
        "event_date",
        "is_read",
        "created_at",
    ]

    ordering = [
        "-created_at",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = Notification.objects.select_related(
            "representative",
            "representative__user",
            "manager",
            "manager__user",
        )

        is_read = self.request.query_params.get("is_read")
        notification_type = self.request.query_params.get(
            "type"
        )

        if is_read is not None:
            normalized_value = is_read.lower()

            if normalized_value == "true":
                queryset = queryset.filter(is_read=True)

            elif normalized_value == "false":
                queryset = queryset.filter(is_read=False)

        if notification_type:
            queryset = queryset.filter(
                notification_type=notification_type,
            )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()

class NotificationDetailView(
    generics.RetrieveUpdateAPIView
):
    serializer_class = NotificationSerializer
    permission_classes = [NotificationAccessPermission]

    http_method_names = [
        "get",
        "patch",
        "head",
        "options",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = Notification.objects.select_related(
            "representative",
            "representative__user",
            "manager",
            "manager__user",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()

class NotificationMarkReadView(APIView):
    permission_classes = [NotificationAccessPermission]

    def patch(self, request, pk):
        role = get_user_role(request.user)

        queryset = Notification.objects.select_related(
            "representative",
            "representative__user",
            "manager",
            "manager__user",
        )

        if role == "general_manager":
            notification = get_object_or_404(
                queryset,
                pk=pk,
            )

        elif role == "manager":
            notification = get_object_or_404(
                queryset,
                pk=pk,
                manager=request.user.manager_profile,
            )

        elif role == "representative":
            notification = get_object_or_404(
                queryset,
                pk=pk,
                representative__user=request.user,
            )

        else:
            return Response(
                {
                    "detail": "Permission denied.",
                },
                status=status.HTTP_403_FORBIDDEN,
            )

        self.check_object_permissions(
            request,
            notification,
        )

        notification.is_read = True
        notification.save(
            update_fields=[
                "is_read",
            ]
        )

        serializer = NotificationSerializer(
            notification,
            context={
                "request": request,
            },
        )

        return Response(serializer.data)

class NotificationMarkAllReadView(APIView):
    permission_classes = [NotificationAccessPermission]

    def patch(self, request):
        role = get_user_role(request.user)

        queryset = Notification.objects.filter(
            is_read=False,
        )

        if role == "general_manager":
            pass

        elif role == "manager":
            queryset = queryset.filter(
                manager=request.user.manager_profile,
            )

        elif role == "representative":
            queryset = queryset.filter(
                representative__user=request.user,
            )

        else:
            return Response(
                {
                    "detail": "Permission denied.",
                },
                status=status.HTTP_403_FORBIDDEN,
            )

        updated_count = queryset.update(
            is_read=True,
        )

        return Response(
            {
                "success": True,
                "message": "Notifications marked as read.",
                "updated_count": updated_count,
            }
        )

class NotificationUnreadCountView(APIView):
    permission_classes = [NotificationAccessPermission]

    def get(self, request):
        role = get_user_role(request.user)

        queryset = Notification.objects.filter(
            is_read=False,
        )

        if role == "general_manager":
            pass

        elif role == "manager":
            queryset = queryset.filter(
                manager=request.user.manager_profile,
            )

        elif role == "representative":
            queryset = queryset.filter(
                representative__user=request.user,
            )

        else:
            return Response(
                {
                    "unread_count": 0,
                }
            )

        return Response(
            {
                "unread_count": queryset.count(),
            }
        )

class GenerateDueNotificationsView(APIView):
    permission_classes = [NotificationAccessPermission]

    def post(self, request):
        created_count = generate_due_notifications()

        return Response(
            {
                "success": True,
                "message": "Due notifications generated.",
                "created_count": created_count,
            },
            status=status.HTTP_200_OK,
        )  

class DashboardSummaryView(APIView):
    permission_classes = [DashboardAccessPermission]

    def get(self, request):
        user = request.user
        role = get_user_role(user)

        today = timezone.localdate()
        month_start = today.replace(day=1)
        upcoming_events_end = today + timedelta(days=30)

        representatives = Representative.objects.all()
        doctors = Doctor.objects.all()
        pharmacies = Pharmacy.objects.all()
        all_reports = VisitReport.objects.all()
        gifts = Gift.objects.all()
        leaves = RepresentativeLeave.objects.all()
        notifications = Notification.objects.all()
        events = CustomerEvent.objects.all()

        if role == "manager":
            manager = user.manager_profile

            representatives = representatives.filter(
                manager=manager,
            )

            doctors = doctors.filter(
                representative__manager=manager,
            )

            pharmacies = pharmacies.filter(
                representative__manager=manager,
            )

            all_reports = all_reports.filter(
                representative__manager=manager,
            )

            gifts = gifts.filter(
                representative__manager=manager,
            )

            leaves = leaves.filter(
                representative__manager=manager,
            )

            notifications = notifications.filter(
                manager=manager,
            )

            events = events.filter(
                representative__manager=manager,
            )

        elif role == "representative":
            representative = user.representative_profile

            representatives = representatives.filter(
                id=representative.id,
            )

            doctors = doctors.filter(
                representative=representative,
            )

            pharmacies = pharmacies.filter(
                representative=representative,
            )

            all_reports = all_reports.filter(
                representative=representative,
            )

            gifts = gifts.filter(
                representative=representative,
            )

            leaves = leaves.filter(
                representative=representative,
            )

            notifications = notifications.filter(
                representative=representative,
            )

            events = events.filter(
                representative=representative,
            )

        elif role != "general_manager":
            return Response(
                {
                    "detail": "Permission denied.",
                },
                status=403,
            )

        completed_reports = all_reports.filter(
            is_draft=False,
        )

        data = {
            "role": role,
            "date": today,
            "representatives_count": representatives.count(),
            "doctors_count": doctors.count(),
            "pharmacies_count": pharmacies.count(),

            "supportive_doctors_count": doctors.filter(
                is_supportive=True,
            ).count(),

            "non_supportive_doctors_count": doctors.filter(
                is_supportive=False,
            ).count(),

            "supportive_pharmacies_count": pharmacies.filter(
                is_supportive=True,
            ).count(),

            "non_supportive_pharmacies_count": pharmacies.filter(
                is_supportive=False,
            ).count(),

            "today_reports_count": completed_reports.filter(
                visit_date=today,
            ).count(),

            "monthly_reports_count": completed_reports.filter(
                visit_date__gte=month_start,
                visit_date__lte=today,
            ).count(),

            "draft_reports_count": all_reports.filter(
                is_draft=True,
            ).count(),

            "pending_leave_requests_count": leaves.filter(
                status=RepresentativeLeave.STATUS_PENDING,
            ).count(),

            "due_recurring_gifts_count": gifts.filter(
                is_periodic=True,
                delivered=False,
                next_reminder_date__isnull=False,
                next_reminder_date__lte=today,
            ).count(),

            "upcoming_events_count": events.filter(
                event_date__gte=today,
                event_date__lte=upcoming_events_end,
            ).count(),

            "unread_notifications_count": notifications.filter(
                is_read=False,
            ).count(),
        }

        return Response(data)

class MonthlyReportSummaryView(APIView):
    permission_classes = [DashboardAccessPermission]

    def get(self, request):
        user = request.user
        role = get_user_role(user)

        today = timezone.localdate()

        try:
            year = int(
                request.query_params.get(
                    "year",
                    today.year,
                )
            )

            month = int(
                request.query_params.get(
                    "month",
                    today.month,
                )
            )

        except ValueError:
            return Response(
                {
                    "detail": (
                        "Year and month must be valid numbers."
                    )
                },
                status=400,
            )

        if month < 1 or month > 12:
            return Response(
                {
                    "detail": "Month must be between 1 and 12.",
                },
                status=400,
            )

        representatives = Representative.objects.select_related(
            "user",
            "manager",
            "manager__user",
        )

        if role == "manager":
            representatives = representatives.filter(
                manager=user.manager_profile,
            )

        elif role == "representative":
            representatives = representatives.filter(
                user=user,
            )

        elif role != "general_manager":
            return Response(
                {
                    "detail": "Permission denied.",
                },
                status=403,
            )

        representatives = representatives.annotate(
            completed_reports_count=Count(
                "visit_reports",
                filter=Q(
                    visit_reports__visit_date__year=year,
                    visit_reports__visit_date__month=month,
                    visit_reports__is_draft=False,
                ),
            ),
            draft_reports_count=Count(
                "visit_reports",
                filter=Q(
                    visit_reports__visit_date__year=year,
                    visit_reports__visit_date__month=month,
                    visit_reports__is_draft=True,
                ),
            ),
        ).order_by(
            "user__first_name",
            "user__last_name",
            "user__username",
        )

        results = []

        for representative in representatives:
            representative_name = (
                representative.user.get_full_name()
                or representative.user.username
            )

            manager_name = None

            if representative.manager:
                manager_name = (
                    representative.manager.user.get_full_name()
                    or representative.manager.user.username
                )

            results.append(
                {
                    "representative_id": representative.id,
                    "representative_name": representative_name,
                    "manager_id": (
                        representative.manager_id
                    ),
                    "manager_name": manager_name,
                    "completed_reports_count": (
                        representative.completed_reports_count
                    ),
                    "draft_reports_count": (
                        representative.draft_reports_count
                    ),
                }
            )

        return Response(
            {
                "year": year,
                "month": month,
                "results": results,
            }
        )

class TodayCompletedReportsView(generics.ListAPIView):
    serializer_class = VisitReportSerializer
    permission_classes = [DashboardAccessPermission]

    filter_backends = [
        filters.SearchFilter,
        filters.OrderingFilter,
    ]

    search_fields = [
        "report",
        "notes",
        "doctor__name",
        "pharmacy__name",
        "representative__user__username",
        "representative__user__first_name",
        "representative__user__last_name",
    ]

    ordering = [
        "-created_at",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)
        today = timezone.localdate()

        queryset = VisitReport.objects.filter(
            visit_date=today,
            is_draft=False,
        ).select_related(
            "doctor",
            "pharmacy",
            "representative",
            "representative__user",
            "representative__manager",
        )

        if role == "general_manager":
            return queryset

        if role == "manager":
            return queryset.filter(
                representative__manager=user.manager_profile,
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()        