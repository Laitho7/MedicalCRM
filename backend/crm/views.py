from datetime import timedelta

from django.contrib.auth import authenticate
from django.db import transaction
from django.db.models import Count, Exists, Max, OuterRef, Q, Prefetch
from django.http import Http404
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import filters, generics, status
from rest_framework.pagination import PageNumberPagination
from rest_framework.authtoken.models import Token
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.parsers import FormParser, MultiPartParser
from rest_framework.response import Response
from rest_framework.exceptions import APIException
from rest_framework.views import APIView

from .models import (
    Area,
    CustomerEvent,
    Doctor,
    DoctorProfile,
    DoctorProfileRelationship,
    Gift,
    Manager,
    Notification,
    ProductManager,
    ProductQuestion,
    Pharmacy,
    Representative,
    RepresentativeLeave,
    ReportCelebration,
    VisitReport,
    VisitReportUserState,
)
from .serializers import DoctorProfileSerializer, DoctorProfileRelationshipSerializer, ProductQuestionSerializer, ProductManagerSerializer
from .services import create_notification_if_missing
from .report_scope import (
    apply_report_request_filters,
    report_owner_governorate_q,
    scope_report_queryset,
)
from .permissions import (
    CustomerEventAccessPermission,
    DashboardAccessPermission,
    DoctorAccessPermission,
    GeneralManagerWritePermission,
    AreaAccessPermission,
    GiftAccessPermission,
    IsGeneralManager,
    NotificationAccessPermission,
    PharmacyAccessPermission,
    RepresentativeAccessPermission,
    RepresentativeLeaveAccessPermission,
    IsManagerOrGeneralManager,
    VisitReportAccessPermission,
    get_user_role,
    scope_manager_representatives,
    scope_manager_queryset,
    scope_notification_queryset,
)
from .monthly_summary import SummaryParameterError, build_summary
from .smart_search import SmartSearchFilter, StableOrderingFilter, parse_search_date


class StaffDeletionConflict(APIException):
    status_code = status.HTTP_409_CONFLICT
    default_detail = (
        "This staff account has related business history and cannot be deleted. "
        "Disable the account instead."
    )


class DoctorProfileListCreateView(generics.ListCreateAPIView):
    serializer_class = DoctorProfileSerializer
    permission_classes = [IsAuthenticated]
    filter_backends = [SmartSearchFilter, StableOrderingFilter]
    search_fields = ["name", "specialty", "phone"]
    ordering = ["name", "id"]

    def get_queryset(self):
        return DoctorProfile.objects.all().prefetch_related("locations", "relationships__related_profile", "inverse_relationships__profile")

    def perform_create(self, serializer):
        if get_user_role(self.request.user) != "general_manager":
            from rest_framework.exceptions import PermissionDenied
            raise PermissionDenied("Only the general manager can create shared doctor profiles.")
        serializer.save()


class DoctorProfileDetailView(generics.RetrieveUpdateDestroyAPIView):
    serializer_class = DoctorProfileSerializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        return DoctorProfile.objects.all().prefetch_related("locations", "relationships__related_profile", "inverse_relationships__profile")

    def check_object_permissions(self, request, obj):
        super().check_object_permissions(request, obj)
        if request.method not in ("GET", "HEAD", "OPTIONS") and get_user_role(request.user) != "general_manager":
            from rest_framework.exceptions import PermissionDenied
            raise PermissionDenied("Only the general manager can edit shared doctor information.")


class DoctorProfileRelationshipListCreateView(generics.ListCreateAPIView):
    serializer_class = DoctorProfileRelationshipSerializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        qs = DoctorProfileRelationship.objects.select_related("profile", "related_profile")
        role = get_user_role(self.request.user)
        if role == "representative":
            return qs.filter(Q(profile__locations__representative__user=self.request.user) | Q(related_profile__locations__representative__user=self.request.user)).distinct()
        if role == "manager":
            return qs.filter(Q(profile__locations__in=scope_manager_queryset(Doctor.objects.all(), self.request.user)) | Q(related_profile__locations__in=scope_manager_queryset(Doctor.objects.all(), self.request.user))).distinct()
        if role == "general_manager":
            return qs
        if role == "report_monitor":
            return qs
        return qs.none()

    def perform_create(self, serializer):
        if get_user_role(self.request.user) != "general_manager":
            from rest_framework.exceptions import PermissionDenied
            raise PermissionDenied("Only the general manager can edit doctor relationships.")
        serializer.save()


class DoctorProfileRelationshipDetailView(generics.RetrieveUpdateDestroyAPIView):
    serializer_class = DoctorProfileRelationshipSerializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        qs = DoctorProfileRelationship.objects.select_related("profile", "related_profile")
        role = get_user_role(self.request.user)
        if role == "representative":
            return qs.filter(Q(profile__locations__representative__user=self.request.user) | Q(related_profile__locations__representative__user=self.request.user)).distinct()
        if role == "manager":
            scoped_doctors = scope_manager_queryset(Doctor.objects.all(), self.request.user)
            return qs.filter(Q(profile__locations__in=scoped_doctors) | Q(related_profile__locations__in=scoped_doctors)).distinct()
        if role == "general_manager":
            return qs
        if role == "report_monitor":
            return qs
        return qs.none()

    def perform_update(self, serializer):
        if get_user_role(self.request.user) != "general_manager":
            from rest_framework.exceptions import PermissionDenied
            raise PermissionDenied("Only the general manager can edit doctor relationships.")
        serializer.save()

    def perform_destroy(self, instance):
        if get_user_role(self.request.user) != "general_manager":
            from rest_framework.exceptions import PermissionDenied
            raise PermissionDenied("Only the general manager can remove doctor relationships.")
        instance.delete()


class DoctorRelationshipView(APIView):
    permission_classes = [DoctorAccessPermission]

    def _doctor_queryset(self, request):
        user = request.user
        role = get_user_role(user)
        queryset = Doctor.objects.select_related("doctor_profile")
        if role == "general_manager":
            return queryset

        if role == "report_monitor":
            return queryset
        if role == "manager":
            return scope_manager_queryset(queryset, user)
        if role == "representative":
            return queryset.filter(representative__user=user)
        return queryset.none()
    def _payload(self, doctor):
        relationships = []
        if doctor.doctor_profile_id:
            profile = DoctorProfile.objects.prefetch_related(
                "relationships__related_profile",
                "inverse_relationships__profile",
            ).get(pk=doctor.doctor_profile_id)
            relationships = DoctorProfileSerializer(profile).data["relationships"]
        return {
            "doctor_profile_id": doctor.doctor_profile_id,
            "relationships": relationships,
        }

    def get(self, request, pk):
        doctor = get_object_or_404(self._doctor_queryset(request), pk=pk)
        return Response(self._payload(doctor))

    def post(self, request, pk):
        if get_user_role(request.user) != "general_manager":
            from rest_framework.exceptions import PermissionDenied
            raise PermissionDenied("Only the general manager can edit doctor relationships.")

        doctor_id = request.data.get("related_doctor")
        if not doctor_id:
            return Response({"related_doctor": "This field is required."}, status=status.HTTP_400_BAD_REQUEST)

        scoped_doctors = self._doctor_queryset(request)
        with transaction.atomic():
            doctor = get_object_or_404(scoped_doctors.select_for_update(), pk=pk)
            related_doctor = get_object_or_404(scoped_doctors.select_for_update(), pk=doctor_id)
            if doctor.pk == related_doctor.pk:
                return Response({"detail": "A doctor cannot relate to itself."}, status=status.HTTP_400_BAD_REQUEST)

            def ensure_profile(location):
                if location.doctor_profile_id:
                    return location.doctor_profile
                profile = DoctorProfile.objects.create(
                    name=location.name,
                    specialty=location.specialty,
                    phone=location.phone,
                    rating=location.rating,
                )
                Doctor.objects.filter(pk=location.pk).update(doctor_profile=profile)
                location.doctor_profile = profile
                return profile

            profile = ensure_profile(doctor)
            related_profile = ensure_profile(related_doctor)
            serializer = DoctorProfileRelationshipSerializer(data={
                "profile": profile.pk,
                "related_profile": related_profile.pk,
                "relation_type": request.data.get("relation_type"),
                "note": request.data.get("note", ""),
            })
            serializer.is_valid(raise_exception=True)
            serializer.save()
            return Response(self._payload(doctor), status=status.HTTP_201_CREATED)


class ProductQuestionListCreateView(generics.ListCreateAPIView):
    serializer_class = ProductQuestionSerializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        role = get_user_role(self.request.user)
        qs = ProductQuestion.objects.select_related("report", "report__doctor", "report__pharmacy", "asking_representative__user", "assigned_product_manager__user")
        if role == "product_manager":
            return qs.filter(assigned_product_manager__user=self.request.user)
        if role == "representative":
            return qs.filter(asking_representative__user=self.request.user)
        return qs.none()

    def perform_create(self, serializer):
        user = self.request.user
        if get_user_role(user) != "representative":
            from rest_framework.exceptions import PermissionDenied
            raise PermissionDenied("Only representatives can ask product questions.")
        managers = ProductManager.objects.filter(is_active=True)
        assigned = serializer.validated_data.get("assigned_product_manager")
        if not assigned:
            if managers.count() != 1:
                from rest_framework.exceptions import ValidationError
                raise ValidationError({"assigned_product_manager": "Choose a Product Manager."})
            assigned = managers.first()
        if not assigned.is_active:
            from rest_framework.exceptions import ValidationError
            raise ValidationError({"assigned_product_manager": "The Product Manager is inactive."})
        question = serializer.save(asking_representative=user.representative_profile, assigned_product_manager=assigned)
        create_notification_if_missing(
            product_manager=assigned,
            notification_type=Notification.TYPE_OTHER,
            source_key=f"product-question:{question.pk}",
            title="New product question",
            message=f"{question.sender_display_name} asked a question about report #{question.report_id}.",
        )


class ProductManagerListView(generics.ListAPIView):
    serializer_class = ProductManagerSerializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        if get_user_role(self.request.user) not in {"representative", "product_manager", "general_manager", "manager"}:
            return ProductManager.objects.none()
        return ProductManager.objects.filter(is_active=True).select_related("user").order_by("user__first_name", "user__username")


class ProductQuestionDetailView(generics.RetrieveUpdateAPIView):
    serializer_class = ProductQuestionSerializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        role = get_user_role(self.request.user)
        qs = ProductQuestion.objects.select_related("report", "report__doctor", "report__pharmacy", "asking_representative__user", "assigned_product_manager__user")
        if role == "product_manager":
            return qs.filter(assigned_product_manager__user=self.request.user)
        if role == "representative":
            return qs.filter(asking_representative__user=self.request.user)
        return qs.none()

    def perform_update(self, serializer):
        if get_user_role(self.request.user) != "product_manager":
            from rest_framework.exceptions import PermissionDenied
            raise PermissionDenied("Only the assigned Product Manager can answer this question.")
        if set(self.request.data.keys()) - {"answer_text", "answer_version"}:
            from rest_framework.exceptions import ValidationError
            raise ValidationError({"detail": "Only answer_text can be changed by a Product Manager."})
        from django.db import transaction
        from rest_framework.exceptions import APIException, ValidationError

        class AnswerConflict(APIException):
            status_code = 409
            default_detail = "This answer has changed. Reload the question before editing again."

        question = serializer.instance
        answer = serializer.validated_data.get("answer_text")
        if not isinstance(answer, str) or not answer.strip():
            raise ValidationError({"answer_text": "Enter a non-empty answer."})
        editing = question.status == ProductQuestion.STATUS_ANSWERED
        version = self.request.data.get("answer_version")
        # Older clients may submit the first answer, but must never overwrite one.
        if version is None and not editing:
            version = 0
        if type(version) is not int or version < 0:
            raise ValidationError({"answer_version": "Reload the question and supply its integer answer_version."})
        now = timezone.now()
        changes = dict(answer_text=answer.strip(), status=ProductQuestion.STATUS_ANSWERED, answer_version=version + 1)
        if editing:
            changes.update(answer_edited_at=now, answer_editor_id=self.request.user.pk)
        else:
            changes["answered_at"] = now
        with transaction.atomic():
            # Keep the version predicate on the UPDATE itself. A joined scope
            # queryset can turn it into a snapshot-based PK subquery on PostgreSQL.
            updated = ProductQuestion.objects.filter(
                pk=question.pk,
                assigned_product_manager_id=self.request.user.product_manager_profile.pk,
                answer_version=version,
                status=question.status,
            ).update(**changes)
            if not updated:
                raise AnswerConflict()
            question.refresh_from_db()
            if not editing:
                create_notification_if_missing(
                    representative=question.asking_representative,
                    notification_type=Notification.TYPE_OTHER,
                    source_key=f"product-question-answered:{question.pk}",
                    title="Product question answered",
                    message=f"Your product question for report #{question.report_id} has been answered.",
                )
    default_code = "staff_deletion_conflict"


class OptionalCRMPageNumberPagination(PageNumberPagination):
    page_size = 25
    page_size_query_param = "page_size"
    max_page_size = 100

    def paginate_queryset(self, queryset, request, view=None):
        # Preserve the existing unpaginated contract for non-list consumers;
        # the Flutter list screens opt in with an explicit page size.
        if "page" not in request.query_params and "page_size" not in request.query_params:
            return None
        return super().paginate_queryset(queryset, request, view)


def _csv_values(request, name):
    return [item.strip() for item in request.query_params.get(name, "").split(",") if item.strip()]


def _customer_list_queryset(queryset, request, customer_type):
    """Apply management filters after permission scoping and before pagination."""
    classification = _csv_values(request, "classification") or _csv_values(request, "rating")
    if classification:
        normalized = ["" if value.upper() == "UNRATED" else value for value in classification]
        queryset = queryset.filter(Q(rating__in=[value for value in normalized if value]) | (Q(rating__isnull=True) | Q(rating="") if "" in normalized else Q(pk__in=[])))

    statuses = _csv_values(request, "operational_status")
    if statuses:
        queryset = queryset.filter(operational_status__in=statuses)
    representatives = _csv_values(request, "representative") or _csv_values(request, "representative_id")
    if representatives:
        queryset = queryset.filter(representative_id__in=[int(value) for value in representatives if value.isdigit()])
    governorates = _csv_values(request, "governorate")
    if governorates:
        queryset = queryset.filter(representative__governorate__in=governorates)
    areas = _csv_values(request, "area") or _csv_values(request, "area_id")
    if areas:
        queryset = queryset.filter(area_id__in=[int(value) for value in areas if value.isdigit()])

    for field in ("specialty", "not_supportive_reason"):
        value = request.query_params.get(field)
        if value:
            queryset = queryset.filter(**{f"{field}__icontains": value})
    for field in ("is_supportive", "interested_in_social_media"):
        value = request.query_params.get(field)
        if value is not None and value.lower() in {"true", "false"}:
            queryset = queryset.filter(**{field: value.lower() == "true"})
    for field, relation in (("has_phone", "phone"), ("has_address", "address")):
        value = request.query_params.get(field)
        if value is not None and value.lower() in {"true", "false"}:
            exists = Q(**{f"{relation}__isnull": False}) & ~Q(**{relation: ""})
            queryset = queryset.filter(exists if value.lower() == "true" else ~exists)
    linked = request.query_params.get("has_linked_customers")
    if linked is not None and linked.lower() in {"true", "false"}:
        relation = "related_pharmacies" if customer_type == "doctor" else "related_doctors"
        queryset = queryset.filter(
            Q(**{f"{relation}__isnull": True}) if linked.lower() == "false"
            else ~Q(**{f"{relation}__isnull": True})
        ).distinct()

    today = timezone.localdate()
    before = request.query_params.get("last_visit_before")
    after = request.query_params.get("last_visit_after")
    if before:
        parsed = parse_search_date(before)
        if parsed:
            queryset = queryset.filter(_last_qualifying_visit__lte=parsed)
    if after:
        parsed = parse_search_date(after)
        if parsed:
            queryset = queryset.filter(_last_qualifying_visit__gte=parsed)
    overdue = request.query_params.get("without_visit_days") or request.query_params.get("overdue_days")
    if overdue and overdue.isdigit():
        threshold = today - timedelta(days=int(overdue))
        queryset = queryset.filter(Q(_last_qualifying_visit__isnull=True) | Q(_last_qualifying_visit__lte=threshold))
    if request.query_params.get("no_visit_history", "").lower() == "true":
        queryset = queryset.filter(_qualifying_report_count=0)
    report_start = parse_search_date(request.query_params.get("report_start")) if request.query_params.get("report_start") else None
    report_end = parse_search_date(request.query_params.get("report_end")) if request.query_params.get("report_end") else None
    min_count = request.query_params.get("min_report_count")
    max_count = request.query_params.get("max_report_count")
    if min_count and min_count.isdigit():
        queryset = queryset.filter(_period_report_count__gte=int(min_count))
    if max_count and max_count.isdigit():
        queryset = queryset.filter(_period_report_count__lte=int(max_count))
    return queryset


def _annotate_customer_visits(queryset, request):
    from django.db.models import DateField, IntegerField, Subquery, Value
    from django.db.models.functions import Coalesce
    # Indexed correlated aggregates avoid grouping every customer/relation
    # before pagination. Historical ownership remains on the report; a
    # customer's current assignee does not restrict their submitted history.
    customer_field = "doctor_id" if queryset.model is Doctor else "pharmacy_id"
    reports = VisitReport.objects.filter(
        **{customer_field: OuterRef("pk")}, is_draft=False,
    ).order_by()
    start = parse_search_date(request.query_params.get("report_start")) if request.query_params.get("report_start") else None
    end = parse_search_date(request.query_params.get("report_end")) if request.query_params.get("report_end") else None
    history_predicates = {
        'last_visit_before', 'last_visit_after', 'without_visit_days',
        'overdue_days', 'no_visit_history', 'min_report_count', 'max_report_count',
    }
    if any(request.query_params.get(key) for key in history_predicates) or any(
        key in request.query_params.get('ordering', '')
        for key in ('_last_qualifying_visit', '_qualifying_report_count', '_period_report_count')
    ):
        # Filtering/sorting by history must inspect all matching customers.
        # Aggregate that history once instead of repeating correlated scans
        # for both the count and every history predicate.
        submitted = Q(visits__is_draft=False)
        period = submitted
        if start:
            period &= Q(visits__visit_date__gte=start)
        if end:
            period &= Q(visits__visit_date__lte=end)
        return queryset.annotate(
            _last_qualifying_visit=Max('visits__visit_date', filter=submitted, output_field=DateField()),
            _qualifying_report_count=Count('visits__visit_date', filter=submitted, distinct=True),
            _period_report_count=Count('visits__visit_date', filter=period, distinct=True),
        )
    period_reports = reports
    if start:
        period_reports = period_reports.filter(visit_date__gte=start)
    if end:
        period_reports = period_reports.filter(visit_date__lte=end)
    def count_dates(source):
        return Coalesce(Subquery(source.values(customer_field).annotate(
            total=Count("visit_date", distinct=True),
        ).values("total")[:1], output_field=IntegerField()), Value(0))
    return queryset.annotate(
        _last_qualifying_visit=Subquery(reports.values(customer_field).annotate(
            latest=Max("visit_date"),
        ).values("latest")[:1], output_field=DateField()),
        _qualifying_report_count=count_dates(reports),
        _period_report_count=count_dates(period_reports),
    )
from .serializers import (
    AreaSerializer,
    CustomerEventSerializer,
    DoctorSerializer,
    GiftSerializer,
    ManagerSerializer,
    NotificationSerializer,
    DoctorProfileSerializer,
    DoctorProfileRelationshipSerializer,
    ProductQuestionSerializer,
    ProductManagerSerializer,
    PharmacySerializer,
    PushDeviceRegistrationSerializer,
    PushDeviceUnregisterSerializer,
    RepresentativeLeaveSerializer,
    RepresentativeSerializer,
    UserSerializer,
    VisitReportSerializer,
)
from .services import (
    customer_events_between,
    create_notification_if_missing,
    generate_due_notifications,
)
from .customer_import import commit_customer_workbook, validation_error_response
from .push_devices import register_push_device, unregister_push_device


class CustomerImportPreviewView(APIView):
    permission_classes = [IsAuthenticated, IsGeneralManager]
    parser_classes = [MultiPartParser, FormParser]

    def post(self, request):
        _, result = validation_error_response(request.FILES.get("file"))
        response_status = status.HTTP_200_OK if result["can_import"] else status.HTTP_400_BAD_REQUEST
        return Response(result, status=response_status)


class CustomerImportCommitView(APIView):
    permission_classes = [IsAuthenticated, IsGeneralManager]
    parser_classes = [MultiPartParser, FormParser]

    def post(self, request):
        result = commit_customer_workbook(request.FILES.get("file"))
        if "can_import" in result:
            return Response(result, status=status.HTTP_400_BAD_REQUEST)
        return Response(result, status=status.HTTP_201_CREATED)


class PushDeviceRegisterView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        if get_user_role(request.user) == "report_monitor":
            return Response({"detail": "Permission denied."}, status=status.HTTP_403_FORBIDDEN)
        serializer = PushDeviceRegistrationSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        device = register_push_device(
            user=request.user,
            validated_data=serializer.validated_data,
        )
        return Response({
            "success": True,
            "refresh_required": device.registration_refresh_required,
        }, status=status.HTTP_200_OK)


class PushDeviceUnregisterView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        if get_user_role(request.user) == "report_monitor":
            return Response({"detail": "Permission denied."}, status=status.HTTP_403_FORBIDDEN)
        serializer = PushDeviceUnregisterSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        unregister_push_device(
            user=request.user,
            installation_id=serializer.validated_data[
                "firebase_installation_id"
            ],
        )
        return Response({"success": True}, status=status.HTTP_200_OK)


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

        if hasattr(user, "product_manager_profile"):
            if not user.product_manager_profile.is_active:
                return Response(
                    {
                        "success": False,
                        "message": "This Product Manager account is disabled.",
                    },
                    status=status.HTTP_403_FORBIDDEN,
                )

        valid_role = (
            hasattr(user, "manager_profile")
            or hasattr(user, "representative_profile")
            or hasattr(user, "product_manager_profile")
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
        SmartSearchFilter,
        StableOrderingFilter,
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

        if role == "report_monitor":
            return queryset

        if role == "manager":
            return scope_manager_representatives(queryset, user)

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

        if role == "report_monitor":
            return queryset

        if role == "manager":
            return scope_manager_representatives(queryset, user)

        if role == "representative":
            return queryset.filter(
                user=user,
            )

        return queryset.none()

    def perform_destroy(self, instance):
        if (
            instance.doctors.exists()
            or instance.pharmacies.exists()
            or instance.visit_reports.exists()
            or instance.gifts.exists()
            or instance.customer_events.exists()
            or instance.leaves.exists()
            or instance.notifications.exists()
        ):
            raise StaffDeletionConflict()

        with transaction.atomic():
            user = instance.user
            instance.delete()
            user.delete()


class AreaListCreateView(generics.ListCreateAPIView):
    serializer_class = AreaSerializer
    permission_classes = [GeneralManagerWritePermission]

    filter_backends = [
        SmartSearchFilter,
        StableOrderingFilter,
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

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)
        queryset = Area.objects.all().order_by("name")
        if role == "general_manager":
            return queryset

        if role == "report_monitor":
            return queryset
        from .permissions import allowed_governorates
        return queryset.filter(Q(governorate__isnull=True) | Q(governorate__in=allowed_governorates(user)))

    def perform_create(self, serializer):
        role = get_user_role(self.request.user)
        if role == "representative":
            serializer.save(governorate=self.request.user.representative_profile.governorate)
        else:
            serializer.save()


class AreaDetailView(generics.RetrieveUpdateDestroyAPIView):
    serializer_class = AreaSerializer
    permission_classes = [GeneralManagerWritePermission]

    def get_queryset(self):
        return AreaListCreateView.get_queryset(self)


class ManagerListCreateView(generics.ListCreateAPIView):
    serializer_class = ManagerSerializer
    permission_classes = [IsGeneralManager]

    filter_backends = [
        SmartSearchFilter,
        StableOrderingFilter,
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
        if instance.representatives.exists() or instance.notifications.exists():
            raise StaffDeletionConflict(
                "This manager has assigned representatives or related notification "
                "history and cannot be deleted. Reassign representatives if needed, "
                "then disable the account instead."
            )

        with transaction.atomic():
            user = instance.user
            instance.delete()
            user.delete()

class DoctorListCreateView(generics.ListCreateAPIView):
    serializer_class = DoctorSerializer
    permission_classes = [DoctorAccessPermission]
    pagination_class = OptionalCRMPageNumberPagination
    customer_classification_ordering = True

    filter_backends = [
        SmartSearchFilter,
        StableOrderingFilter,
    ]

    search_fields = [
        "name",
        "area__name",
        "nearest_pharmacy__name",
        "phone",
        "operational_status",
        "operational_status_note",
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
        "operational_status",
        "representative__user__first_name",
        "representative__user__last_name",
        "area__name",
        "_last_qualifying_visit",
        "_qualifying_report_count",
        "_period_report_count",
    ]

    ordering = [
        "name",
        "id",
    ]

    def get_ordering(self, request):
        ordering = super().get_ordering(request) or ["name"]
        return ordering if any(item.lstrip("-") == "id" for item in ordering) else [*ordering, "id"]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = Doctor.objects.select_related(
            "representative",
            "representative__user",
            "representative__manager",
            "area",
        ).prefetch_related(
            Prefetch(
                "related_pharmacies",
                queryset=Pharmacy.objects.select_related(
                    "area", "representative", "representative__manager"
                ),
            )
        )

        if role == "general_manager":
            scoped = queryset

        if role == "report_monitor":
            scoped = queryset

        if role == "manager":
            scoped = scope_manager_queryset(queryset, user)

        if role == "representative":
            scoped = queryset.filter(
                representative__user=user,
            )
        if role not in {"general_manager", "report_monitor", "manager", "representative"}:
            return queryset.none()
        return _customer_list_queryset(_annotate_customer_visits(scoped, self.request), self.request, "doctor")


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
        ).prefetch_related(
            Prefetch(
                "related_pharmacies",
                queryset=Pharmacy.objects.select_related(
                    "area", "representative", "representative__manager"
                ),
            )
        )
        if role == "general_manager":
            scoped = queryset

        if role == "report_monitor":
            scoped = queryset

        if role == "manager":
            scoped = scope_manager_queryset(queryset, user)

        if role == "representative":
            scoped = queryset.filter(
                representative__user=user,
            )
        if role not in {"general_manager", "report_monitor", "manager", "representative"}:
            return queryset.none()
        return scoped

    def perform_destroy(self, instance):
        if instance.visits.exists() or instance.gifts.exists() or instance.events.exists():
            raise StaffDeletionConflict("This doctor has reports, gifts, or events. Remove or archive related history before deleting the customer.")
        instance.delete()

class PharmacyListCreateView(generics.ListCreateAPIView):
    serializer_class = PharmacySerializer
    permission_classes = [PharmacyAccessPermission]
    pagination_class = OptionalCRMPageNumberPagination
    customer_classification_ordering = True

    filter_backends = [
        SmartSearchFilter,
        StableOrderingFilter,
    ]

    search_fields = [
        "name",
        "pharmacist_name",
        "phone",
        "area__name",
        "operational_status",
        "operational_status_note",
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
        "operational_status",
        "is_supportive",
        "representative__user__first_name",
        "representative__user__last_name",
        "area__name",
        "_last_qualifying_visit",
        "_qualifying_report_count",
        "_period_report_count",
    ]

    ordering = [
        "name",
        "id",
    ]

    def get_ordering(self, request):
        ordering = super().get_ordering(request) or ["name"]
        return ordering if any(item.lstrip("-") == "id" for item in ordering) else [*ordering, "id"]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        queryset = Pharmacy.objects.select_related(
            "representative",
            "representative__user",
            "representative__manager",
            "area",
        ).prefetch_related(
            Prefetch(
                "related_doctors",
                queryset=Doctor.objects.select_related(
                    "area", "representative", "representative__manager"
                ),
            )
        )

        if role == "general_manager":
            scoped = queryset

        if role == "report_monitor":
            scoped = queryset

        if role == "manager":
            scoped = scope_manager_queryset(queryset, user)

        if role == "representative":
            scoped = queryset.filter(
                representative__user=user,
            )
        if role not in {"general_manager", "report_monitor", "manager", "representative"}:
            return queryset.none()
        return _customer_list_queryset(_annotate_customer_visits(scoped, self.request), self.request, "pharmacy")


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
        ).prefetch_related(
            Prefetch(
                "related_doctors",
                queryset=Doctor.objects.select_related(
                    "area", "representative", "representative__manager"
                ),
            )
        )
        if role == "general_manager":
            return queryset

        if role == "report_monitor":
            return queryset

        if role == "manager":
            return scope_manager_queryset(queryset, user)

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()      

    def perform_destroy(self, instance):
        if instance.visits.exists() or instance.gifts.exists() or instance.events.exists():
            raise StaffDeletionConflict("This pharmacy has reports, gifts, or events. Remove or archive related history before deleting the customer.")
        instance.delete()

class VisitReportListCreateView(generics.ListCreateAPIView):
    serializer_class = VisitReportSerializer
    permission_classes = [VisitReportAccessPermission]
    pagination_class = OptionalCRMPageNumberPagination

    filter_backends = [
        SmartSearchFilter,
        StableOrderingFilter,
    ]

    search_fields = [
        "report",
        "doctor__name",
        "pharmacy__name",
        "visit_date",
        "representative__user__username",
        "representative__user__first_name",
        "representative__user__last_name",
    ]

    ordering_fields = [
        "id",
        "visit_date",
        "is_draft",
        "created_at",
        "updated_at",
    ]

    ordering = [
        "-visit_date",
        "-created_at",
        "-id",
    ]

    def _base_queryset(self):
        user = self.request.user
        return VisitReport.objects.select_related(
            "doctor",
            "doctor__area",
            "doctor__representative",
            "pharmacy",
            "pharmacy__area",
            "pharmacy__representative",
            "representative",
            "representative__user",
            "representative__manager",
        ).prefetch_related(
            "doctor__related_pharmacies__area",
            "pharmacy__related_doctors__area",
            Prefetch(
                "user_states",
                queryset=VisitReportUserState.objects.filter(user=user),
            ),
            "product_questions",
        )

    def get_queryset(self):
        user = self.request.user
        queryset = self._base_queryset()
        queryset = apply_report_request_filters(
            queryset,
            self.request,
            user,
        )
        return scope_report_queryset(queryset, user)

    def _viewer_unread_queryset(self, queryset):
        read_state = VisitReportUserState.objects.filter(
            report_id=OuterRef("pk"),
            user=self.request.user,
            is_read=True,
        )
        return queryset.annotate(_viewer_has_read=Exists(read_state)).filter(
            _viewer_has_read=False
        )

    def _governorate_counts(self):
        user = self.request.user
        queryset = scope_report_queryset(
            apply_report_request_filters(
                self._base_queryset(),
                self.request,
                user,
                exclude_governorate=True,
            ),
            user,
        )
        visible_governorates = _visible_report_governorates(user)
        read_state = VisitReportUserState.objects.filter(
            report_id=OuterRef("pk"), user=user, is_read=True
        )
        return [
            {
                "name": name,
                "unread_count": queryset.filter(
                    report_owner_governorate_q(name)
                )
                .annotate(_viewer_has_read=Exists(read_state))
                .filter(_viewer_has_read=False)
                .distinct()
                .count(),
            }
            for name in visible_governorates
        ]

    def list(self, request, *args, **kwargs):
        # The paginated report response is the single source of truth for the
        # page and its counters.  The client must never infer the filtered
        # total from the number of rows in this page.
        queryset = self.filter_queryset(self.get_queryset())
        filtered_total = queryset.count()
        viewer_unread_count = self._viewer_unread_queryset(queryset).count()
        bookmarked_count = queryset.filter(
            user_states__user=request.user,
            user_states__is_bookmarked=True,
        ).distinct().count()
        page = self.paginate_queryset(queryset)
        if page is None:
            return Response(self.get_serializer(queryset, many=True).data)

        serializer = self.get_serializer(page, many=True)
        response = self.get_paginated_response(serializer.data)
        response.data.update(
            {
                "filtered_total": filtered_total,
                "viewer_unread_count": viewer_unread_count,
                "filtered_unread_count": viewer_unread_count,
                "loaded_count": len(serializer.data),
                "bookmarked_count": bookmarked_count,
                "governorates": self._governorate_counts(),
            }
        )
        return response


class VisitReportDetailView(
    generics.RetrieveUpdateDestroyAPIView
):
    serializer_class = VisitReportSerializer
    permission_classes = [VisitReportAccessPermission]

    def get_queryset(self):
        user = self.request.user
        queryset = VisitReport.objects.select_related(
            "doctor",
            "doctor__area",
            "doctor__representative",
            "pharmacy",
            "pharmacy__area",
            "pharmacy__representative",
            "representative",
            "representative__user",
            "representative__manager",
        ).prefetch_related(
            "doctor__related_pharmacies__area",
            "pharmacy__related_doctors__area",
            Prefetch(
                "user_states",
                queryset=VisitReportUserState.objects.filter(user=user),
            ),
            "product_questions",
        )

        return scope_report_queryset(queryset, user)

    def perform_update(self, serializer):
        # Coordinate the intentional unread reset with report-state writes.
        # The same report-row lock is used by the state endpoints below.
        with transaction.atomic():
            instance = VisitReport.objects.select_for_update().get(
                pk=serializer.instance.pk
            )
            serializer.instance = instance
            instance = serializer.save()
            if not instance.is_draft:
                # Surface submitted edits again in every manager/GM inbox that
                # previously opened the report. Representative state/bookmarks
                # and ProductQuestion records remain untouched.
                VisitReportUserState.objects.filter(
                    report=instance,
                    user__manager_profile__isnull=False,
                ).update(is_read=False, updated_at=timezone.now())


def _effective_report_representative(report):
    if report.representative is not None:
        return report.representative
    customer = report.doctor or report.pharmacy
    return customer.representative if customer is not None else None


def _celebration_payload(event, *, report_available=True):
    payload = {
        "id": event.id,
        "report_id": event.report_id,
        "recipient_representative": event.recipient_id,
        "recipient_name": event.recipient.user.get_full_name() or event.recipient.user.username,
        "sent_at": event.sent_at,
        "acknowledged_at": event.acknowledged_at,
        "report_available": report_available,
    }
    if report_available:
        report = event.report
        customer = report.doctor or report.pharmacy
        payload.update({
            "customer_name": customer.name if customer else None,
            "customer_type": "doctor" if report.doctor else "pharmacy" if report.pharmacy else None,
            "visit_date": report.visit_date,
            "report_excerpt": (report.report or "")[:240],
        })
    return payload


class VisitReportEvaluationView(APIView):
    permission_classes = [IsAuthenticated]

    def _get_report(self, request, pk, *, lock=False):
        queryset = _manager_report_queryset(
            request.user,
            with_related=not lock,
        ).filter(pk=pk)
        if lock:
            queryset = queryset.select_for_update()
        return get_object_or_404(queryset)

    def get(self, request, pk):
        report = self._get_report(request, pk)
        return Response({
            "evaluation_rating": report.evaluation_rating,
            "evaluation_evaluator_name": (
                report.evaluation_evaluator.get_full_name()
                or report.evaluation_evaluator.username
            ) if report.evaluation_evaluator else None,
            "evaluation_evaluated_at": report.evaluation_evaluated_at,
        })

    def patch(self, request, pk):
        if get_user_role(request.user) != "general_manager":
            return Response(
                {"detail": "Only the general manager can modify report evaluations."},
                status=status.HTTP_403_FORBIDDEN,
            )
        if "rating" not in request.data:
            return Response(
                {"rating": "Provide an integer from 1 to 5, or null to clear the evaluation."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        rating = request.data.get("rating")
        if rating is not None and (
            isinstance(rating, bool)
            or not isinstance(rating, int)
            or rating < 1
            or rating > 5
        ):
            return Response(
                {"rating": "Rating must be an integer from 1 to 5, or null."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        with transaction.atomic():
            report = self._get_report(request, pk, lock=True)
            if rating is None:
                report.evaluation_rating = None
                report.evaluation_evaluator = None
                report.evaluation_evaluated_at = None
            else:
                report.evaluation_rating = rating
                report.evaluation_evaluator = request.user
                report.evaluation_evaluated_at = timezone.now()
            report.save(update_fields=[
                "evaluation_rating",
                "evaluation_evaluator",
                "evaluation_evaluated_at",
            ])
        return self.get(request, pk)


class VisitReportCelebrationSendView(APIView):
    permission_classes = [IsGeneralManager]

    def post(self, request, pk):
        idempotency_key = (
            request.headers.get("Idempotency-Key")
            or request.data.get("idempotency_key")
        )
        if not isinstance(idempotency_key, str) or not idempotency_key.strip():
            return Response(
                {"detail": "An Idempotency-Key is required."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        idempotency_key = idempotency_key.strip()
        if len(idempotency_key) > 100:
            return Response(
                {"detail": "Idempotency-Key is too long."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        with transaction.atomic():
            report = get_object_or_404(
                _manager_report_queryset(
                    request.user,
                    with_related=False,
                ).select_for_update(),
                pk=pk,
            )
            existing_key = ReportCelebration.objects.filter(
                idempotency_key=idempotency_key,
            ).first()
            if existing_key is not None and existing_key.report_id != report.id:
                return Response(
                    {"detail": "This Idempotency-Key was already used for another report."},
                    status=status.HTTP_409_CONFLICT,
                )
            existing = ReportCelebration.objects.select_related(
                "recipient__user",
                "report__doctor",
                "report__pharmacy",
            ).filter(report=report).first()
            if existing is not None:
                return Response(_celebration_payload(existing), status=status.HTTP_200_OK)

            recipient = _effective_report_representative(report)
            if (
                recipient is None
                or recipient.user is None
                or not recipient.is_active
                or not recipient.user.is_active
            ):
                return Response(
                    {"detail": "This report has no valid representative recipient."},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            event = ReportCelebration.objects.create(
                report=report,
                recipient=recipient,
                idempotency_key=idempotency_key,
            )
            event = ReportCelebration.objects.select_related(
                "recipient__user",
                "report__doctor",
                "report__pharmacy",
            ).get(pk=event.pk)
        return Response(_celebration_payload(event), status=status.HTTP_201_CREATED)


class PendingReportCelebrationsView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        if get_user_role(request.user) != "representative":
            return Response([])
        events = list(
            ReportCelebration.objects.filter(
                recipient__user=request.user,
                acknowledged_at__isnull=True,
                report__is_draft=False,
            ).select_related(
                "recipient__user",
                "report__doctor",
                "report__pharmacy",
            )
        )
        visible_report_ids = set(
            scope_report_queryset(
                VisitReport.objects.filter(pk__in=[event.report_id for event in events]),
                request.user,
            ).values_list("id", flat=True)
        )
        return Response([
            _celebration_payload(
                event,
                report_available=event.report_id in visible_report_ids,
            )
            for event in events
        ])


class ReportCelebrationAcknowledgeView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request, pk):
        if get_user_role(request.user) != "representative":
            raise Http404
        with transaction.atomic():
            event = get_object_or_404(
                ReportCelebration.objects.select_for_update().select_related("recipient__user"),
                pk=pk,
                recipient__user=request.user,
            )
            if event.acknowledged_at is None:
                event.acknowledged_at = timezone.now()
                event.save(update_fields=["acknowledged_at"])
        return Response({"id": event.id, "acknowledged_at": event.acknowledged_at})


def _manager_report_queryset(user, *, with_related=True):
    queryset = VisitReport.objects.filter(is_draft=False)
    if with_related:
        queryset = queryset.select_related(
            "doctor",
            "doctor__area",
            "doctor__representative",
            "pharmacy",
            "pharmacy__area",
            "pharmacy__representative",
            "representative__user",
            "representative__manager",
        )
    return scope_report_queryset(queryset, user)


def _viewer_unread_report_queryset(queryset, user):
    read_state = VisitReportUserState.objects.filter(
        report_id=OuterRef("pk"), user=user, is_read=True
    )
    return queryset.annotate(_viewer_has_read=Exists(read_state)).filter(
        _viewer_has_read=False
    )


def _bulk_report_state_response(queryset, user, *, is_read):
    with transaction.atomic():
        # Lock every report in a stable order before reading or creating viewer
        # state. Single-state PATCH uses the same report-row lock.
        scoped_ids = list(
            queryset.order_by().values_list("id", flat=True).distinct()
        )
        locked_report_ids = list(
            VisitReport.objects.select_for_update()
            .filter(id__in=scoped_ids)
            .order_by("id")
            .values_list("id", flat=True)
        )
        state_by_report = {
            state.report_id: state
            for state in VisitReportUserState.objects.select_for_update().filter(
                user=user,
                report_id__in=locked_report_ids,
            )
        }

        if is_read:
            changed_ids = [
                report_id
                for report_id in locked_report_ids
                if not state_by_report.get(report_id)
                or not state_by_report[report_id].is_read
            ]
            existing_ids = set(state_by_report).intersection(changed_ids)
            if existing_ids:
                VisitReportUserState.objects.filter(
                    user=user,
                    report_id__in=existing_ids,
                ).update(is_read=True, updated_at=timezone.now())
            missing_ids = set(changed_ids) - existing_ids
            if missing_ids:
                VisitReportUserState.objects.bulk_create(
                    [
                        VisitReportUserState(
                            report_id=report_id,
                            user=user,
                            is_read=True,
                        )
                        for report_id in missing_ids
                    ]
                )
        else:
            changed_ids = [
                report_id
                for report_id in locked_report_ids
                if state_by_report.get(report_id)
                and state_by_report[report_id].is_read
            ]
            if changed_ids:
                VisitReportUserState.objects.filter(
                    user=user,
                    report_id__in=changed_ids,
                ).update(is_read=False, updated_at=timezone.now())

        states = VisitReportUserState.objects.filter(
            user=user,
            report_id__in=changed_ids,
        ).order_by("report_id").values(
            "report_id", "is_read", "is_bookmarked"
        )
        return Response(
            {
                "updated_count": len(changed_ids),
                "updated_ids": changed_ids,
                "states": list(states),
            }
        )


def _bulk_report_filter_queryset(request):
    return apply_report_request_filters(
        _manager_report_queryset(request.user),
        request,
        request.user,
        default_submitted=True,
    )


REPORT_GOVERNORATES = (
    "Damascus",
    "Aleppo",
    "Homs",
    "Latakia",
    "Tartus",
)


def _visible_report_governorates(user):
    role = get_user_role(user)
    if role == "general_manager":
        return list(REPORT_GOVERNORATES)
    visible = list(
        scope_manager_representatives(
            Representative.objects.all(), user
        )
        .filter(governorate__in=REPORT_GOVERNORATES)
        .values_list("governorate", flat=True)
        .distinct()
    )
    visible.sort(key=lambda value: REPORT_GOVERNORATES.index(value))
    return visible


class VisitReportMetadataView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        base_queryset = _manager_report_queryset(request.user)
        queryset = apply_report_request_filters(
            base_queryset,
            request,
            request.user,
            default_submitted=True,
        )
        governorate_queryset = apply_report_request_filters(
            base_queryset,
            request,
            request.user,
            default_submitted=True,
            exclude_governorate=True,
        )
        visible_governorates = _visible_report_governorates(request.user)

        read_state = VisitReportUserState.objects.filter(
            report_id=OuterRef("pk"), user=request.user, is_read=True
        )
        unread_queryset = queryset.annotate(_viewer_has_read=Exists(read_state)).filter(
            _viewer_has_read=False
        )
        governorate_counts = {}
        for name in visible_governorates:
            governorate_unread = (
                governorate_queryset
                .filter(
                    # The same effective-owner rule is used by the list and
                    # representative filters.  This query is intentionally
                    # per governorate to avoid counting join duplicates.
                    Q(representative__governorate=name)
                    | Q(
                        representative__isnull=True,
                        doctor__representative__governorate=name,
                    )
                    | Q(
                        representative__isnull=True,
                        pharmacy__representative__governorate=name,
                    )
                )
                .annotate(_viewer_has_read=Exists(read_state))
                .filter(_viewer_has_read=False)
                .distinct()
                .count()
            )
            governorate_counts[name] = governorate_unread
        return Response({
            "total_count": queryset.count(),
            "unread_count": unread_queryset.count(),
            "bookmarked_count": queryset.filter(
                user_states__user=request.user,
                user_states__is_bookmarked=True,
            ).distinct().count(),
            "governorates": [
                {"name": name, "unread_count": governorate_counts[name]}
                for name in visible_governorates
            ],
        })


class VisitReportStateView(APIView):
    permission_classes = [IsAuthenticated]

    def _get_locked_report(self, request, pk):
        scoped_id = (
            _manager_report_queryset(request.user)
            .filter(pk=pk)
            .order_by()
            .values_list("pk", flat=True)
            .distinct()
            .first()
        )
        if scoped_id is None:
            raise Http404
        return get_object_or_404(
            VisitReport.objects.select_for_update(), pk=scoped_id
        )

    def patch(self, request, pk):
        supplied_fields = [
            field
            for field in ("is_read", "is_bookmarked")
            if field in request.data
        ]
        invalid_fields = [
            field
            for field in supplied_fields
            if not isinstance(request.data[field], bool)
        ]
        if invalid_fields:
            return Response(
                {field: "Expected a boolean." for field in invalid_fields},
                status=status.HTTP_400_BAD_REQUEST,
            )

        with transaction.atomic():
            report = self._get_locked_report(request, pk)
            state = VisitReportUserState.objects.filter(
                report=report,
                user=request.user,
            ).first()
            if state is None and supplied_fields:
                state = VisitReportUserState.objects.create(
                    report=report,
                    user=request.user,
                )
            if state is not None and supplied_fields:
                for field in supplied_fields:
                    setattr(state, field, request.data[field])
                state.save(update_fields=[*supplied_fields, "updated_at"])
                state = VisitReportUserState.objects.get(pk=state.pk)

            return Response({
                "is_read": bool(state and state.is_read),
                "is_bookmarked": bool(state and state.is_bookmarked),
            })


class VisitReportBulkReadView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        report_ids = request.data.get("report_ids")
        if not isinstance(report_ids, list) or not all(
            isinstance(report_id, int) and not isinstance(report_id, bool)
            for report_id in report_ids
        ):
            return Response(
                {"detail": "report_ids must be a list of integer IDs."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        scoped_queryset = _manager_report_queryset(request.user).filter(
            id__in=set(report_ids)
        )
        return _bulk_report_state_response(
            scoped_queryset,
            request.user,
            is_read=True,
        )


class VisitReportBulkStatePreviewView(APIView):
    permission_classes = [IsManagerOrGeneralManager]

    def get(self, request):
        queryset = _bulk_report_filter_queryset(request)
        return Response(
            {
                "matching_count": queryset.count(),
                "unread_count": _viewer_unread_report_queryset(
                    queryset, request.user
                ).count(),
            }
        )


class VisitReportBulkStateView(APIView):
    permission_classes = [IsManagerOrGeneralManager]

    def post(self, request):
        is_read = request.data.get("is_read")
        if not isinstance(is_read, bool):
            return Response(
                {"detail": "is_read must be a boolean."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        scope = request.data.get("scope", "selected")
        if scope not in {"selected", "matching"}:
            return Response(
                {"detail": "scope must be selected or matching."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        if scope == "matching":
            if "report_ids" in request.data:
                return Response(
                    {"detail": "Matching scope cannot include report_ids."},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            queryset = _bulk_report_filter_queryset(request)
        else:
            report_ids = request.data.get("report_ids")
            if not isinstance(report_ids, list) or not all(
                isinstance(report_id, int) and not isinstance(report_id, bool)
                for report_id in report_ids
            ):
                return Response(
                    {"detail": "report_ids must be a list of integer IDs."},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            queryset = _manager_report_queryset(request.user).filter(
                id__in=set(report_ids)
            )

        return _bulk_report_state_response(
            queryset,
            request.user,
            is_read=is_read,
        )

class DraftReportListView(generics.ListAPIView):
    serializer_class = VisitReportSerializer
    permission_classes = [VisitReportAccessPermission]

    filter_backends = [
        SmartSearchFilter,
        StableOrderingFilter,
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

        if role == "report_monitor":
            return queryset.none()

        if role == "manager":
            return scope_manager_queryset(queryset, user)

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()         

class GiftListCreateView(generics.ListCreateAPIView):
    serializer_class = GiftSerializer
    permission_classes = [GiftAccessPermission]

    filter_backends = [
        SmartSearchFilter,
        StableOrderingFilter,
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

        doctor_id = self.request.query_params.get("doctor_id")
        pharmacy_id = self.request.query_params.get("pharmacy_id")
        if doctor_id:
            queryset = queryset.filter(doctor_id=doctor_id)
        if pharmacy_id:
            queryset = queryset.filter(pharmacy_id=pharmacy_id)

        if self.request.query_params.get("trashed", "").lower() == "true":
            queryset = queryset.filter(cancelled=True)
        else:
            queryset = queryset.filter(cancelled=False)

        if role == "general_manager":
            return queryset

        if role == "manager":
            return scope_manager_queryset(queryset, user)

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
            return scope_manager_queryset(queryset, user)

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()    

    def perform_destroy(self, instance):
        if instance.delivered:
            from rest_framework.exceptions import ValidationError
            raise ValidationError("Delivered gifts remain in history and cannot be removed.")
        if self.request.query_params.get("permanent", "").lower() == "true":
            if instance.is_periodic and instance.recurrence_series_id:
                Gift.objects.filter(
                    recurrence_series_id=instance.recurrence_series_id,
                    delivered=False,
                    cancelled=True,
                ).delete()
            elif not instance.delivered and instance.cancelled:
                instance.delete()
            else:
                raise ValidationError("Only trashed undelivered gifts can be permanently deleted.")
            return
        if instance.is_periodic:
            scope = (
                Gift.objects.filter(
                    recurrence_series_id=instance.recurrence_series_id,
                    delivered=False,
                    gift_date__gte=timezone.localdate(),
                    cancelled=False,
                )
                if instance.recurrence_series_id
                else Gift.objects.filter(pk=instance.pk)
            )
            scope.update(cancelled=True, next_reminder_date=None)
        else:
            instance.cancelled = True
            instance.next_reminder_date = None
            instance.save(update_fields=["cancelled", "next_reminder_date", "updated_at"])

class DueGiftReminderListView(generics.ListAPIView):
    serializer_class = GiftSerializer
    permission_classes = [GiftAccessPermission]

    filter_backends = [
        SmartSearchFilter,
        StableOrderingFilter,
    ]

    search_fields = [
        "gift_type",
        "doctor__name",
        "pharmacy__name",
    ]

    ordering = [
        "gift_date",
    ]

    def get_queryset(self):
        user = self.request.user
        role = get_user_role(user)

        today = timezone.localdate()

        queryset = Gift.objects.filter(
            delivered=False,
            cancelled=False,
            gift_date__lte=today,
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
            return scope_manager_queryset(queryset, user)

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
        SmartSearchFilter,
        StableOrderingFilter,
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

        doctor_id = self.request.query_params.get("doctor_id")
        pharmacy_id = self.request.query_params.get("pharmacy_id")
        if doctor_id:
            queryset = queryset.filter(doctor_id=doctor_id)
        if pharmacy_id:
            queryset = queryset.filter(pharmacy_id=pharmacy_id)

        if role == "general_manager":
            return queryset

        if role == "manager":
            return scope_manager_queryset(queryset, user)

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
            return scope_manager_queryset(queryset, user)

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

        queryset = customer_events_between(
            CustomerEvent.objects.all(),
            today,
            end_date,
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
            return scope_manager_queryset(queryset, user)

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

        queryset = customer_events_between(
            CustomerEvent.objects.all(),
            today,
            today,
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
            return scope_manager_queryset(queryset, user)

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
        SmartSearchFilter,
        StableOrderingFilter,
    ]

    search_fields = [
        "reason",
        "representative__user__username",
        "representative__user__first_name",
        "representative__user__last_name",
    ]

    ordering_fields = [
        "id",
        "start_date",
        "end_date",
        "created_at",
        "updated_at",
    ]

    ordering = [
        "-created_at",
    ]

    def perform_create(self, serializer):
        leave = serializer.save()
        representative = leave.representative
        title = "Representative leave registered"
        message = f"{representative} registered leave from {leave.start_date} to {leave.end_date}."
        source_key = f"leave:{leave.id}:leave:{leave.start_date.isoformat()}"
        if representative.manager:
            create_notification_if_missing(
                manager=representative.manager,
                notification_type=Notification.TYPE_LEAVE,
                title=title,
                message=message,
                event_date=leave.start_date,
                source_key=source_key,
            )
        for general_manager in Manager.objects.filter(
            role=Manager.ROLE_GENERAL_MANAGER,
            is_active=True,
        ):
            create_notification_if_missing(
                manager=general_manager,
                notification_type=Notification.TYPE_LEAVE,
                title=title,
                message=message,
                event_date=leave.start_date,
                source_key=source_key,
            )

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
            return scope_manager_queryset(queryset, user)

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
            return scope_manager_queryset(queryset, user)

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()       

class NotificationListView(generics.ListAPIView):
    serializer_class = NotificationSerializer
    permission_classes = [NotificationAccessPermission]

    filter_backends = [
        SmartSearchFilter,
        StableOrderingFilter,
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

        queryset = Notification.objects.select_related(
            "representative",
            "representative__user",
            "manager",
            "manager__user",
            "product_manager",
            "product_manager__user",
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

        return scope_notification_queryset(queryset, user)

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

        queryset = Notification.objects.select_related(
            "representative",
            "representative__user",
            "manager",
            "manager__user",
            "product_manager",
            "product_manager__user",
        )

        return scope_notification_queryset(queryset, user)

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

        if role not in ["general_manager", "manager", "representative"]:
            return Response(
                {
                    "detail": "Permission denied.",
                },
                status=status.HTTP_403_FORBIDDEN,
            )

        notification = get_object_or_404(
            scope_notification_queryset(queryset, request.user),
            pk=pk,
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

        if role not in ["general_manager", "manager", "representative"]:
            return Response(
                {
                    "detail": "Permission denied.",
                },
                status=status.HTTP_403_FORBIDDEN,
            )

        queryset = scope_notification_queryset(queryset, request.user)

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

        if role not in ["general_manager", "manager", "representative"]:
            return Response(
                {
                    "unread_count": 0,
                }
            )

        queryset = scope_notification_queryset(queryset, request.user)

        return Response(
            {
                "unread_count": queryset.count(),
            }
        )

class GenerateDueNotificationsView(APIView):
    permission_classes = [IsGeneralManager]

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

        if role == "report_monitor":
            # Report Monitor sees report/customer summary counts only; do not
            # expose gift, event, leave, or notification data through the
            # dashboard aggregate.
            all_reports = all_reports.filter(is_draft=False)
            gifts = Gift.objects.none()
            leaves = RepresentativeLeave.objects.none()
            notifications = Notification.objects.none()
            events = CustomerEvent.objects.none()
        elif role == "manager":
            manager = user.manager_profile

            representatives = scope_manager_representatives(representatives, user)
            doctors = scope_manager_queryset(doctors, user)
            pharmacies = scope_manager_queryset(pharmacies, user)
            all_reports = scope_manager_queryset(
                all_reports,
                user,
                ("representative", "doctor__representative", "pharmacy__representative"),
            )
            gifts = scope_manager_queryset(gifts, user)
            leaves = scope_manager_queryset(leaves, user)

            notifications = notifications.filter(
                manager=manager,
            )

            events = scope_manager_queryset(events, user)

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

        elif role not in {"general_manager", "report_monitor"}:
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

            "reports_last_7_days_count": completed_reports.filter(
                visit_date__gte=today - timedelta(days=6),
                visit_date__lte=today,
            ).count(),

            "monthly_reports_count": completed_reports.filter(
                visit_date__gte=month_start,
                visit_date__lte=today,
            ).count(),

            "draft_reports_count": all_reports.filter(
                is_draft=True,
            ).count(),

            "active_or_upcoming_leaves_count": leaves.filter(
                end_date__gte=today,
            ).count(),

            "due_recurring_gifts_count": gifts.filter(
                is_periodic=True,
                delivered=False,
                cancelled=False,
                gift_date__lte=today,
            ).count(),

            "upcoming_events_count": customer_events_between(
                events,
                today,
                upcoming_events_end,
            ).count(),

            "unread_notifications_count": notifications.filter(
                is_read=False,
            ).count(),
        }

        return Response(data)

class MonthlyReportSummaryView(APIView):
    permission_classes = [DashboardAccessPermission]

    def get(self, request):
        try:
            data = build_summary(request.user, request.query_params)
        except (SummaryParameterError, ValueError) as exc:
            return Response({"detail": str(exc)}, status=400)
        return Response(data)

class TodayCompletedReportsView(generics.ListAPIView):
    serializer_class = VisitReportSerializer
    permission_classes = [DashboardAccessPermission]

    filter_backends = [
        SmartSearchFilter,
        StableOrderingFilter,
    ]

    search_fields = [
        "report",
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

        if role == "report_monitor":
            return queryset

        if role == "manager":
            return scope_manager_queryset(
                queryset,
                user,
                ("representative", "doctor__representative", "pharmacy__representative"),
            )

        if role == "representative":
            return queryset.filter(
                representative__user=user,
            )

        return queryset.none()
