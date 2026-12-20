import uuid

from django.contrib.auth.models import User
from django.db import transaction
from django.db.models import Exists, OuterRef, Q
from django.db.models.functions import Lower, Trim
from django.utils import timezone
from rest_framework import serializers

from .models import (
    Area,
    CUSTOMER_PHONE_MAX_LENGTH,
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
    PushDevice,
    Representative,
    RepresentativeLeave,
    VisitReport,
    VisitReportUserState,
)
from .services import next_recurrence_date
from .permissions import area_in_user_scope, allowed_governorates, manager_can_access_representative
from .report_scope import apply_report_request_filters, report_owner_representative_q

def get_user_role_for_serializer(user):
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


def _visible_related_customers(serializer, objects):
    """Filter prefetched relationship rows using the existing object scope."""
    request = serializer.context.get("request")
    if not request:
        return list(objects)
    role = get_user_role_for_serializer(request.user)
    if role in {"general_manager", "report_monitor"}:
        visible = objects
    elif role == "representative":
        visible = [
            item for item in objects
            if item.representative and item.representative.user_id == request.user.id
        ]
    elif role == "manager":
        manager = request.user.manager_profile
        governorates = set(manager.governorate_scopes.values_list("governorate", flat=True))
        visible = [
            item for item in objects
            if item.representative and (
                item.representative.manager_id == manager.id
                or item.representative.governorate in governorates
            )
        ]
    else:
        visible = []
    # A ManyToMany normally de-duplicates rows; keep this guard for legacy or
    # custom prefetched data and preserve the first meaningful relationship.
    unique = {}
    for item in visible:
        unique.setdefault(item.pk, item)
    return list(unique.values())

class UserSerializer(serializers.ModelSerializer):
    full_name = serializers.SerializerMethodField()
    role = serializers.SerializerMethodField()
    profile_id = serializers.SerializerMethodField()
    manager_id = serializers.SerializerMethodField()

    class Meta:
        model = User
        fields = [
            "id",
            "username",
            "first_name",
            "last_name",
            "full_name",
            "email",
            "role",
            "profile_id",
            "manager_id",
        ]

    def get_full_name(self, obj):
        return obj.get_full_name() or obj.username

    def get_role(self, obj):
        if hasattr(obj, "manager_profile"):
            manager = obj.manager_profile

            if manager.role == "general_manager":
                return "general_manager"

            return manager.role

        if hasattr(obj, "representative_profile"):
            return "representative"

        if hasattr(obj, "product_manager_profile"):
            return "product_manager"

        if obj.is_superuser:
            return "general_manager"

        return "unknown"

    def get_profile_id(self, obj):
        if hasattr(obj, "manager_profile"):
            return obj.manager_profile.id

        if hasattr(obj, "representative_profile"):
            return obj.representative_profile.id

        if hasattr(obj, "product_manager_profile"):
            return obj.product_manager_profile.id

        return None

    def get_manager_id(self, obj):
        if hasattr(obj, "representative_profile"):
            representative = obj.representative_profile

            if representative.manager:
                return representative.manager.id

        return None

class AreaSerializer(serializers.ModelSerializer):
    class Meta:
        model = Area
        fields = [
            "id",
            "name",
            "governorate",
        ]

    def validate(self, attrs):
        name = " ".join(attrs.get("name", getattr(self.instance, "name", "")).split())
        if not name:
            raise serializers.ValidationError({"name": "Area name is required."})
        attrs["name"] = name
        governorate = attrs.get("governorate", getattr(self.instance, "governorate", None))
        request = self.context.get("request")
        if request and get_user_role_for_serializer(request.user) != "general_manager":
            if governorate not in allowed_governorates(request.user):
                raise serializers.ValidationError({"governorate": "This governorate is outside your permitted scope."})
        duplicate = Area.objects.filter(name__iexact=name, governorate=governorate)
        if self.instance:
            duplicate = duplicate.exclude(pk=self.instance.pk)
        if duplicate.exists():
            raise serializers.ValidationError({"name": "An area with this name already exists in this governorate."})
        return attrs


class ManagerSerializer(serializers.ModelSerializer):
    user_id = serializers.IntegerField(
        source="user.id",
        read_only=True,
    )

    username = serializers.CharField(
        source="user.username",
    )

    first_name = serializers.CharField(
        source="user.first_name",
        required=False,
        allow_blank=True,
    )

    last_name = serializers.CharField(
        source="user.last_name",
        required=False,
        allow_blank=True,
    )

    email = serializers.EmailField(
        source="user.email",
        required=False,
        allow_blank=True,
    )

    full_name = serializers.SerializerMethodField()

    password = serializers.CharField(
        write_only=True,
        required=False,
        min_length=6,
    )

    class Meta:
        model = Manager
        fields = [
            "id",
            "user_id",
            "username",
            "password",
            "first_name",
            "last_name",
            "full_name",
            "email",
            "role",
            "phone",
            "is_active",
        ]

    def get_full_name(self, obj):
        return obj.user.get_full_name() or obj.user.username

    def create(self, validated_data):
        user_data = validated_data.pop("user")
        password = validated_data.pop("password", None)

        if not password:
            raise serializers.ValidationError(
                {
                    "password": "Password is required.",
                }
            )

        username = user_data.get("username", "").strip()

        if not username:
            raise serializers.ValidationError(
                {
                    "username": "Username is required.",
                }
            )

        if User.objects.filter(username=username).exists():
            raise serializers.ValidationError(
                {
                    "username": "This username is already used.",
                }
            )

        user = User.objects.create_user(
            username=username,
            password=password,
            first_name=user_data.get("first_name", ""),
            last_name=user_data.get("last_name", ""),
            email=user_data.get("email", ""),
            is_active=validated_data.get("is_active", True),
        )

        try:
            manager = Manager.objects.create(
                user=user,
                **validated_data,
            )
        except Exception:
            user.delete()
            raise

        return manager

    def update(self, instance, validated_data):
        user_data = validated_data.pop("user", {})
        password = validated_data.pop("password", None)

        user = instance.user

        username = user_data.get(
            "username",
            user.username,
        ).strip()

        duplicate_username = (
            User.objects
            .filter(username=username)
            .exclude(pk=user.pk)
            .exists()
        )

        if duplicate_username:
            raise serializers.ValidationError(
                {
                    "username": "This username is already used.",
                }
            )

        user.username = username
        user.first_name = user_data.get(
            "first_name",
            user.first_name,
        )
        user.last_name = user_data.get(
            "last_name",
            user.last_name,
        )
        user.email = user_data.get(
            "email",
            user.email,
        )

        if password:
            user.set_password(password)

        if "is_active" in validated_data:
            user.is_active = validated_data["is_active"]

        user.save()

        for field, value in validated_data.items():
            setattr(instance, field, value)

        instance.save()

        return instance

class RepresentativeAreaNameField(serializers.CharField):
    """Expose the assigned area's name while accepting it on write."""

    def get_attribute(self, instance):
        return instance.area.name if instance.area else None


def _area_for_representative_name(value):
    normalized_name = value.strip()
    return (
        Area.objects
        .annotate(normalized_name=Lower(Trim("name")))
        .filter(normalized_name__iexact=normalized_name)
        .first()
    ) or Area.objects.create(name=normalized_name)


class RepresentativeSerializer(serializers.ModelSerializer):
    user_id = serializers.IntegerField(
        source="user.id",
        read_only=True,
    )

    username = serializers.CharField(
        source="user.username",
    )

    first_name = serializers.CharField(
        source="user.first_name",
        allow_blank=True,
        required=False,
    )

    last_name = serializers.CharField(
        source="user.last_name",
        allow_blank=True,
        required=False,
    )

    email = serializers.EmailField(
        source="user.email",
        allow_blank=True,
        required=False,
    )

    full_name = serializers.SerializerMethodField()
    manager_name = serializers.SerializerMethodField()
    unread_report_count = serializers.SerializerMethodField()

    area_name = RepresentativeAreaNameField(required=False, allow_blank=False)

    password = serializers.CharField(
        write_only=True,
        required=False,
        min_length=6,
    )

    class Meta:
        model = Representative
        fields = [
            "id",
            "user_id",
            "username",
            "password",
            "first_name",
            "last_name",
            "full_name",
            "email",
            "manager",
            "manager_name",
            "unread_report_count",
            "area",
            "area_name",
            "phone",
            "is_active",
            "governorate",
        ]

    def get_full_name(self, obj):
        return obj.user.get_full_name() or obj.user.username

    def get_manager_name(self, obj):
        if not obj.manager:
            return None

        return (
            obj.manager.user.get_full_name()
            or obj.manager.user.username
        )

    def get_unread_report_count(self, obj):
        request = self.context.get("request")
        user = getattr(request, "user", None)
        role = get_user_role_for_serializer(user)
        if role not in {"manager", "general_manager", "report_monitor"}:
            return 0
        queryset = apply_report_request_filters(
            VisitReport.objects.all(),
            request,
            user,
            default_submitted=True,
            exclude_representative=True,
        ).filter(report_owner_representative_q(obj.id))
        read_state = VisitReportUserState.objects.filter(
            report_id=OuterRef("pk"),
            user=user,
            is_read=True,
        )
        return queryset.annotate(_viewer_has_read=Exists(read_state)).filter(
            _viewer_has_read=False,
        ).count()

    def validate_area_name(self, value):
        return value.strip()

    def validate_manager(self, value):
        if value and value.role != "manager":
            raise serializers.ValidationError(
                "A representative must be assigned to a manager, "
                "not a general manager."
            )

        return value

    def create(self, validated_data):
        user_data = validated_data.pop("user")
        password = validated_data.pop("password", None)
        area_name = validated_data.pop("area_name", None)

        if not password:
            raise serializers.ValidationError(
                {
                    "password": "Password is required.",
                }
            )

        username = user_data.get("username", "").strip()

        if not username:
            raise serializers.ValidationError(
                {
                    "username": "Username is required.",
                }
            )

        if User.objects.filter(username=username).exists():
            raise serializers.ValidationError(
                {
                    "username": "This username is already used.",
                }
            )

        user = User.objects.create_user(
            username=username,
            password=password,
            first_name=user_data.get("first_name", ""),
            last_name=user_data.get("last_name", ""),
            email=user_data.get("email", ""),
            is_active=validated_data.get("is_active", True),
        )

        try:
            if area_name is not None:
                validated_data["area"] = _area_for_representative_name(area_name)
            representative = Representative.objects.create(
                user=user,
                **validated_data,
            )
        except Exception:
            user.delete()
            raise

        return representative

    def update(self, instance, validated_data):
        user_data = validated_data.pop("user", {})
        password = validated_data.pop("password", None)
        area_name = validated_data.pop("area_name", None)

        user = instance.user

        username = user_data.get(
            "username",
            user.username,
        ).strip()

        duplicate_username = (
            User.objects
            .filter(username=username)
            .exclude(pk=user.pk)
            .exists()
        )

        if duplicate_username:
            raise serializers.ValidationError(
                {
                    "username": "This username is already used.",
                }
            )

        user.username = username

        user.first_name = user_data.get(
            "first_name",
            user.first_name,
        )

        user.last_name = user_data.get(
            "last_name",
            user.last_name,
        )

        user.email = user_data.get(
            "email",
            user.email,
        )

        if password:
            user.set_password(password)

        if "is_active" in validated_data:
            user.is_active = validated_data["is_active"]

        user.save()

        if area_name is not None:
            validated_data["area"] = _area_for_representative_name(area_name)

        for field, value in validated_data.items():
            setattr(instance, field, value)

        instance.save()

        return instance

class ScopedAreaCustomerSerializerMixin:
    area_name = serializers.CharField(required=False, allow_blank=False, write_only=True)

    def _resolve_area(self, attrs):
        request = self.context.get("request")
        if request is None:
            return attrs
        area_name = attrs.pop("area_name", None)
        area = attrs.get("area", getattr(self.instance, "area", None))
        if area_name is not None:
            normalized = " ".join(area_name.split())
            governorate = getattr(attrs.get("representative"), "governorate", None)
            if governorate is None and self.instance and self.instance.representative:
                governorate = self.instance.representative.governorate
            matches = Area.objects.filter(name__iexact=normalized)
            allowed = allowed_governorates(request.user)
            scoped_matches = matches.filter(
                Q(governorate__isnull=True) | Q(governorate__in=allowed)
            )
            area = scoped_matches.order_by("id").first()
            if area is None:
                if matches.exists():
                    raise serializers.ValidationError({
                        "area_name": "This area belongs to another governorate.",
                    })
                if get_user_role_for_serializer(request.user) != "general_manager" and not governorate:
                    raise serializers.ValidationError({"area_name": "A governorate is required before creating an area."})
                if governorate not in allowed and get_user_role_for_serializer(request.user) != "general_manager":
                    raise serializers.ValidationError({"area_name": "This area is outside your permitted governorate scope."})
                area = Area.objects.create(name=normalized, governorate=governorate)
            attrs["area"] = area
        if area is not None and not area_in_user_scope(request.user, area):
            raise serializers.ValidationError({"area": "This area is outside your permitted governorate scope."})
        return attrs

    def to_representation(self, instance):
        result = super().to_representation(instance)
        result["area_name"] = instance.area.name if instance.area else None
        return result


class DoctorSerializer(ScopedAreaCustomerSerializerMixin, serializers.ModelSerializer):
    area_name = serializers.CharField(required=False, allow_blank=False, write_only=True)
    phone = serializers.CharField(
        required=False,
        allow_blank=True,
        allow_null=True,
        max_length=CUSTOMER_PHONE_MAX_LENGTH,
    )
    nearest_pharmacy_name = serializers.CharField(source="nearest_pharmacy.name", read_only=True)
    representative_name = serializers.SerializerMethodField()
    doctor_profile_name = serializers.CharField(source="doctor_profile.name", read_only=True)

    related_pharmacy_ids = serializers.PrimaryKeyRelatedField(
        source="related_pharmacies", many=True, queryset=Pharmacy.objects.all(), required=False, write_only=True
    )
    related_pharmacies = serializers.SerializerMethodField()
    last_qualifying_visit_date = serializers.SerializerMethodField()
    days_since_last_qualifying_visit = serializers.SerializerMethodField()
    qualifying_report_count = serializers.IntegerField(source="_qualifying_report_count", read_only=True, default=0)
    period_report_count = serializers.IntegerField(source="_period_report_count", read_only=True, default=0)

    class Meta:
        model = Doctor
        fields = [
            "id",
            "name",
            "doctor_profile",
            "doctor_profile_name",
            "specialty",
            "phone",
            "address",
            "clinic_hours",
            "location_notes",
            "representative",
            "representative_name",
            "rating",
            "operational_status",
            "operational_status_note",
            "area",
            "area_name",
            "nearest_pharmacy",
            "nearest_pharmacy_name",
            "is_supportive",
            "interested_in_social_media",
            "not_supportive_reason",
            "related_pharmacies",
            "related_pharmacy_ids",
            "last_qualifying_visit_date",
            "days_since_last_qualifying_visit",
            "qualifying_report_count",
            "period_report_count",
        ]

    def get_last_qualifying_visit_date(self, obj):
        value = getattr(obj, "_last_qualifying_visit", None)
        return value.isoformat() if value else None

    def get_days_since_last_qualifying_visit(self, obj):
        value = getattr(obj, "_last_qualifying_visit", None)
        return (timezone.localdate() - value).days if value else None

    def get_representative_name(self, obj):
        if not obj.representative:
            return None

        user = obj.representative.user
        return user.get_full_name() or user.username

    def get_related_pharmacies(self, obj):
        if "related_pharmacies" not in getattr(obj, "_prefetched_objects_cache", {}) and not self.context.get("request"):
            return []
        pharmacies = _visible_related_customers(self, obj.related_pharmacies.all())
        return [
            {
                "id": pharmacy.id,
                "name": pharmacy.name,
                "area_name": pharmacy.area.name if pharmacy.area else None,
                "rating": pharmacy.rating,
                "classification": pharmacy.rating,
            }
            for pharmacy in pharmacies
        ]

    def validate_representative(self, representative):
        request = self.context.get("request")

        if not request:
            return representative

        role = get_user_role_for_serializer(request.user)

        if role == "manager":
            manager = request.user.manager_profile

            if not manager_can_access_representative(request.user, representative):
                raise serializers.ValidationError(
                    "You can only assign doctors to your own representatives."
                )

        if role == "representative":
            if representative.user_id != request.user.id:
                raise serializers.ValidationError(
                    "You cannot assign this doctor to another representative."
                )

        return representative

    def validate(self, attrs):
        request = self.context.get("request")
        if request and get_user_role_for_serializer(request.user) == "representative":
            if self.instance and set(attrs) == {"name"}:
                raise serializers.ValidationError({"name": "Doctor identity is not editable on an existing location."})
            if "representative" in request.data:
                raise serializers.ValidationError({
                    "representative": "The assigned representative is set automatically."
                })
            attrs["representative"] = request.user.representative_profile
        attrs = self._resolve_area(attrs)
        is_supportive = attrs.get(
            "is_supportive",
            getattr(self.instance, "is_supportive", None),
        )

        reason = attrs.get(
            "not_supportive_reason",
            getattr(self.instance, "not_supportive_reason", None),
        )

        if is_supportive is False and not reason:
            raise serializers.ValidationError(
                {
                    "not_supportive_reason": (
                        "A reason is required when the doctor "
                        "is not supportive."
                    )
                }
            )

        if is_supportive is True:
            attrs["not_supportive_reason"] = None

        related = attrs.get("related_pharmacies")
        if related is not None and request:
            role = get_user_role_for_serializer(request.user)
            invalid = [
                p for p in related
                if not p.representative
                or not area_in_user_scope(request.user, p.area)
                or (role == "representative" and p.representative.user_id != request.user.id)
            ]
            if invalid or any(not manager_can_access_representative(request.user, p.representative) for p in related if get_user_role_for_serializer(request.user) == "manager"):
                raise serializers.ValidationError({"related_pharmacy_ids": "You can only link pharmacies you are allowed to access."})
        return attrs


class DoctorProfileRelationshipSerializer(serializers.ModelSerializer):
    related_profile_name = serializers.CharField(source="related_profile.name", read_only=True)

    class Meta:
        model = DoctorProfileRelationship
        fields = ["id", "profile", "related_profile", "related_profile_name", "relation_type", "note", "created_at"]
        read_only_fields = ["created_at"]

    def validate(self, attrs):
        profile = attrs.get("profile", getattr(self.instance, "profile", None))
        related_profile = attrs.get("related_profile", getattr(self.instance, "related_profile", None))
        if profile == related_profile:
            raise serializers.ValidationError("A doctor profile cannot relate to itself.")
        if profile and related_profile:
            duplicate = DoctorProfileRelationship.objects.filter(
                Q(profile=profile, related_profile=related_profile)
                | Q(profile=related_profile, related_profile=profile)
            )
            if self.instance:
                duplicate = duplicate.exclude(pk=self.instance.pk)
            if duplicate.exists():
                raise serializers.ValidationError("These doctor profiles already have a relationship.")
        return attrs


class DoctorProfileSerializer(serializers.ModelSerializer):
    locations = serializers.SerializerMethodField()
    relationships = serializers.SerializerMethodField()
    class Meta:
        model = DoctorProfile
        fields = ["id", "name", "specialty", "phone", "contact_information", "rating", "feedback", "notes", "locations", "relationships", "created_at", "updated_at"]
        read_only_fields = ["created_at", "updated_at"]

    def get_relationships(self, obj):
        direct = obj.relationships.select_related("related_profile")
        inverse = obj.inverse_relationships.select_related("profile")
        inverse_relation_types = {
            "parent": "child",
            "child": "parent",
            "spouse": "spouse",
            "sibling": "sibling",
            "colleague_partner": "colleague_partner",
            "professional_referral": "professional_referral",
            "other": "other",
        }
        return [
            {"id": row.id, "profile": obj.id, "related_profile": row.related_profile_id, "related_profile_name": row.related_profile.name, "relation_type": row.relation_type, "note": row.note, "inverse": False}
            for row in direct
        ] + [
            {"id": row.id, "profile": obj.id, "related_profile": row.profile_id, "related_profile_name": row.profile.name, "relation_type": inverse_relation_types.get(row.relation_type, row.relation_type), "note": row.note, "inverse": True}
            for row in inverse
        ]

    def get_locations(self, obj):
        request = self.context.get("request")
        qs = obj.locations.select_related("representative", "area")
        if request:
            role = get_user_role_for_serializer(request.user)
            if role == "representative":
                qs = qs.filter(representative__user=request.user)
            elif role == "manager":
                from .permissions import scope_manager_queryset
                qs = scope_manager_queryset(qs, request.user)
        return DoctorSerializer(qs, many=True, context=self.context).data


class ProductManagerSerializer(serializers.ModelSerializer):
    name = serializers.SerializerMethodField()

    class Meta:
        model = ProductManager
        fields = ["id", "name", "is_active"]

    def get_name(self, obj):
        return obj.user.get_full_name() or obj.user.username


class PharmacySerializer(ScopedAreaCustomerSerializerMixin, serializers.ModelSerializer):
    area_name = serializers.CharField(required=False, allow_blank=False, write_only=True)
    phone = serializers.CharField(
        required=False,
        allow_blank=True,
        allow_null=True,
        max_length=CUSTOMER_PHONE_MAX_LENGTH,
    )
    representative_name = serializers.SerializerMethodField()

    related_doctor_ids = serializers.PrimaryKeyRelatedField(
        source="related_doctors", many=True, queryset=Doctor.objects.all(), required=False, write_only=True
    )
    related_doctors = serializers.SerializerMethodField()
    last_qualifying_visit_date = serializers.SerializerMethodField()
    days_since_last_qualifying_visit = serializers.SerializerMethodField()
    qualifying_report_count = serializers.IntegerField(source="_qualifying_report_count", read_only=True, default=0)
    period_report_count = serializers.IntegerField(source="_period_report_count", read_only=True, default=0)

    class Meta:
        model = Pharmacy
        fields = [
            "id",
            "name",
            "pharmacist_name",
            "phone",
            "representative",
            "representative_name",
            "rating",
            "operational_status",
            "operational_status_note",
            "area",
            "area_name",
            "address",
            "is_supportive",
            "interested_in_social_media",
            "not_supportive_reason",
            "related_doctors",
            "related_doctor_ids",
            "last_qualifying_visit_date",
            "days_since_last_qualifying_visit",
            "qualifying_report_count",
            "period_report_count",
        ]

    def get_last_qualifying_visit_date(self, obj):
        value = getattr(obj, "_last_qualifying_visit", None)
        return value.isoformat() if value else None

    def get_days_since_last_qualifying_visit(self, obj):
        value = getattr(obj, "_last_qualifying_visit", None)
        return (timezone.localdate() - value).days if value else None

    def get_representative_name(self, obj):
        if not obj.representative:
            return None

        user = obj.representative.user
        return user.get_full_name() or user.username

    def get_related_doctors(self, obj):
        if "related_doctors" not in getattr(obj, "_prefetched_objects_cache", {}) and not self.context.get("request"):
            return []
        doctors = _visible_related_customers(self, obj.related_doctors.all())
        return [
            {
                "id": doctor.id,
                "name": doctor.name,
                "area_name": doctor.area.name if doctor.area else None,
                "rating": doctor.rating,
                "classification": doctor.rating,
                "specialty": doctor.specialty,
            }
            for doctor in doctors
        ]

    def validate_representative(self, representative):
        request = self.context.get("request")

        if not request:
            return representative

        role = get_user_role_for_serializer(request.user)

        if role == "manager":
            manager = request.user.manager_profile

            if not manager_can_access_representative(request.user, representative):
                raise serializers.ValidationError(
                    "You can only assign pharmacies to your own representatives."
                )

        if role == "representative":
            if representative.user_id != request.user.id:
                raise serializers.ValidationError(
                    "You cannot assign this pharmacy to another representative."
                )

        return representative

    def validate(self, attrs):
        request = self.context.get("request")
        if request and get_user_role_for_serializer(request.user) == "representative":
            if "representative" in request.data:
                raise serializers.ValidationError({
                    "representative": "The assigned representative is set automatically."
                })
            attrs["representative"] = request.user.representative_profile
        attrs = self._resolve_area(attrs)
        is_supportive = attrs.get(
            "is_supportive",
            getattr(self.instance, "is_supportive", None),
        )

        reason = attrs.get(
            "not_supportive_reason",
            getattr(self.instance, "not_supportive_reason", None),
        )

        if is_supportive is False and not reason:
            raise serializers.ValidationError(
                {
                    "not_supportive_reason": (
                        "A reason is required when the pharmacy "
                        "is not supportive."
                    )
                }
            )

        if is_supportive is True:
            attrs["not_supportive_reason"] = None

        related = attrs.get("related_doctors")
        if related is not None and request:
            role = get_user_role_for_serializer(request.user)
            invalid = [
                d for d in related
                if not d.representative
                or not area_in_user_scope(request.user, d.area)
                or (role == "representative" and d.representative.user_id != request.user.id)
            ]
            if invalid or any(not manager_can_access_representative(request.user, d.representative) for d in related if get_user_role_for_serializer(request.user) == "manager"):
                raise serializers.ValidationError({"related_doctor_ids": "You can only link doctors you are allowed to access."})
        return attrs

class VisitReportSerializer(serializers.ModelSerializer):
    doctor_name = serializers.CharField(
        source="doctor.name",
        read_only=True,
    )

    pharmacy_name = serializers.CharField(
        source="pharmacy.name",
        read_only=True,
    )

    representative_name = serializers.SerializerMethodField()
    report_owner_representative = serializers.SerializerMethodField()
    report_owner_representative_name = serializers.SerializerMethodField()
    customer_name = serializers.SerializerMethodField()
    customer_type = serializers.SerializerMethodField()
    customer_area_name = serializers.SerializerMethodField()
    customer_rating = serializers.SerializerMethodField()
    governorate = serializers.SerializerMethodField()
    is_read = serializers.SerializerMethodField()
    is_bookmarked = serializers.SerializerMethodField()
    related_customers = serializers.SerializerMethodField()
    product_questions = serializers.SerializerMethodField()
    evaluation_evaluator_name = serializers.SerializerMethodField()

    class Meta:
        model = VisitReport
        fields = [
            "id",
            "doctor",
            "doctor_name",
            "pharmacy",
            "pharmacy_name",
            "customer_name",
            "customer_type",
            "customer_area_name",
            "customer_rating",
            "governorate",
            "representative",
            "representative_name",
            "report_owner_representative",
            "report_owner_representative_name",
            "visit_date",
            "report",
            "is_draft",
            "created_at",
            "updated_at",
            "evaluation_rating",
            "evaluation_evaluator_name",
            "evaluation_evaluated_at",
            "is_read",
            "is_bookmarked",
            "related_customers",
            "product_questions",
        ]

        read_only_fields = [
            "created_at",
            "updated_at",
            "evaluation_rating",
            "evaluation_evaluated_at",
        ]

    def get_representative_name(self, obj):
        representative = self._report_owner(obj)
        if not representative:
            return None

        user = representative.user
        return user.get_full_name() or user.username

    def _report_owner(self, obj):
        if obj.representative:
            return obj.representative
        customer = obj.doctor or obj.pharmacy
        return customer.representative if customer else None

    def get_report_owner_representative(self, obj):
        representative = self._report_owner(obj)
        return representative.id if representative else None

    def get_report_owner_representative_name(self, obj):
        representative = self._report_owner(obj)
        if not representative:
            return None
        user = representative.user
        return user.get_full_name() or user.username

    def get_customer_name(self, obj):
        if obj.doctor:
            return obj.doctor.name

        if obj.pharmacy:
            return obj.pharmacy.name

        return None

    def get_customer_type(self, obj):
        if obj.doctor:
            return "doctor"

        if obj.pharmacy:
            return "pharmacy"

        return None

    def get_customer_area_name(self, obj):
        customer = obj.doctor or obj.pharmacy
        return customer.area.name if customer and customer.area else None

    def get_customer_rating(self, obj):
        customer = obj.doctor or obj.pharmacy
        if customer is None or not customer.rating:
            return None
        return customer.rating

    def get_evaluation_evaluator_name(self, obj):
        evaluator = obj.evaluation_evaluator
        if evaluator is None:
            return None
        return evaluator.get_full_name() or evaluator.username

    def get_governorate(self, obj):
        representative = self._report_owner(obj)
        return representative.governorate if representative else None

    def _user_state(self, obj):
        request = self.context.get("request")
        user = getattr(request, "user", None)
        if not user or not user.is_authenticated:
            return None
        cache = getattr(obj, "_prefetched_objects_cache", {})
        if "user_states" in cache:
            # An empty prefetched viewer state means unread/unbookmarked;
            # querying again caused two extra queries for every unread row.
            return next((state for state in cache["user_states"]
                         if state.user_id == user.id), None)
        return obj.user_states.filter(user=user).first()

    def get_is_read(self, obj):
        state = self._user_state(obj)
        return bool(state and state.is_read)

    def get_is_bookmarked(self, obj):
        state = self._user_state(obj)
        return bool(state and state.is_bookmarked)

    def get_related_customers(self, obj):
        if obj.doctor:
            if "related_pharmacies" not in getattr(obj.doctor, "_prefetched_objects_cache", {}) and not self.context.get("request"):
                return []
            return [
                {"id": pharmacy.id, "type": "pharmacy", "name": pharmacy.name, "area_name": pharmacy.area.name if pharmacy.area else None, "rating": pharmacy.rating}
                for pharmacy in obj.doctor.related_pharmacies.all()
            ]
        if obj.pharmacy:
            if "related_doctors" not in getattr(obj.pharmacy, "_prefetched_objects_cache", {}) and not self.context.get("request"):
                return []
            return [
                {"id": doctor.id, "type": "doctor", "name": doctor.name, "area_name": doctor.area.name if doctor.area else None, "rating": doctor.rating}
                for doctor in obj.pharmacy.related_doctors.all()
            ]
        return []

    def get_product_questions(self, obj):
        if "product_questions" not in getattr(obj, "_prefetched_objects_cache", {}):
            return []
        return [
            {
                "id": question.id,
                "question_text": question.question_text,
                "answer_text": question.answer_text,
                "status": question.status,
                "assigned_product_manager": question.assigned_product_manager_id,
                "created_at": question.created_at,
                "answered_at": question.answered_at,
                "answer_edited_at": question.answer_edited_at,
                "answer_editor": question.answer_editor_id,
                "answer_version": question.answer_version,
                "asking_representative_name": question.sender_display_name,
            }
            for question in obj.product_questions.all()
        ]

    def validate(self, attrs):
        request = self.context.get("request")
        representative_was_supplied = "representative" in attrs

        doctor = attrs.get(
            "doctor",
            getattr(self.instance, "doctor", None),
        )

        pharmacy = attrs.get(
            "pharmacy",
            getattr(self.instance, "pharmacy", None),
        )

        if self.instance and "pharmacy" in attrs and "doctor" not in attrs:
            doctor = None
            attrs["doctor"] = None
        if self.instance and "doctor" in attrs and "pharmacy" not in attrs:
            pharmacy = None
            attrs["pharmacy"] = None

        if doctor and pharmacy:
            raise serializers.ValidationError(
                "A report cannot belong to both a doctor and a pharmacy."
            )

        if not doctor and not pharmacy:
            raise serializers.ValidationError(
                "A report must belong to either a doctor or a pharmacy."
            )

        customer = doctor or pharmacy
        customer_field = "doctor" if doctor else "pharmacy"
        customer_representative = customer.representative
        if customer_representative is None:
            raise serializers.ValidationError(
                {
                    customer_field: (
                        "The selected customer must have an assigned "
                        "representative."
                    )
                }
            )

        representative = attrs.get(
            "representative",
            getattr(self.instance, "representative", None),
        )

        if request:
            role = get_user_role_for_serializer(request.user)

            if role == "representative":
                representative = request.user.representative_profile

        if representative_was_supplied or (
            request
            and get_user_role_for_serializer(request.user) == "representative"
        ):
            if representative != customer_representative:
                raise serializers.ValidationError(
                    {
                        customer_field: (
                            "This customer is not assigned to the selected "
                            "representative."
                        )
                    }
                )

        attrs["representative"] = customer_representative

        return attrs    

class ProductQuestionSerializer(serializers.ModelSerializer):
    report_details = VisitReportSerializer(source="report", read_only=True)
    asking_representative_name = serializers.CharField(source="sender_display_name", read_only=True)
    class Meta:
        model = ProductQuestion
        fields = ["id", "report", "report_details", "asking_representative", "asking_representative_name", "assigned_product_manager", "question_text", "answer_text", "status", "created_at", "answered_at", "answer_version", "answer_editor", "answer_edited_at"]
        read_only_fields = ["asking_representative", "status", "created_at", "answered_at", "report_details", "answer_version", "answer_editor", "answer_edited_at"]

    def validate(self, attrs):
        if self.instance is None and attrs.get("answer_text"):
            raise serializers.ValidationError({"answer_text": "Only the assigned Product Manager can answer."})
        return attrs

    def validate_report(self, report):
        if report.is_draft:
            raise serializers.ValidationError("Questions can only be attached to submitted reports.")
        request = self.context.get("request")
        if request and get_user_role_for_serializer(request.user) == "representative":
            if report.representative_id != request.user.representative_profile.id:
                raise serializers.ValidationError("You can only ask about your own submitted reports.")
        return report


class GiftSerializer(serializers.ModelSerializer):
    status = serializers.SerializerMethodField()
    doctor_name = serializers.CharField(
        source="doctor.name",
        read_only=True,
    )

    pharmacy_name = serializers.CharField(
        source="pharmacy.name",
        read_only=True,
    )

    representative_name = serializers.SerializerMethodField()
    customer_name = serializers.SerializerMethodField()
    customer_type = serializers.SerializerMethodField()

    recurrence_display = serializers.CharField(
        source="get_recurrence_frequency_display",
        read_only=True,
    )

    class Meta:
        model = Gift
        fields = [
            "id",
            "doctor",
            "doctor_name",
            "pharmacy",
            "pharmacy_name",
            "customer_name",
            "customer_type",
            "representative",
            "representative_name",
            "gift_type",
            "gift_date",
            "is_periodic",
            "recurrence_frequency",
            "recurrence_display",
            "next_reminder_date",
            "delivered",
            "cancelled",
            "recurrence_series_id",
            "status",
            "notes",
            "created_at",
            "updated_at",
        ]

        read_only_fields = [
            "next_reminder_date",
            "created_at",
            "updated_at",
        ]

    def get_status(self, obj):
        if obj.delivered:
            return "completed"
        if obj.cancelled:
            return "cancelled"
        return "overdue" if obj.gift_date < timezone.localdate() else "upcoming"

    def get_representative_name(self, obj):
        if not obj.representative:
            return None

        user = obj.representative.user
        return user.get_full_name() or user.username

    def get_customer_name(self, obj):
        if obj.doctor:
            return obj.doctor.name

        if obj.pharmacy:
            return obj.pharmacy.name

        return None

    def get_customer_type(self, obj):
        if obj.doctor:
            return "doctor"

        if obj.pharmacy:
            return "pharmacy"

        return None

    def validate(self, attrs):
        request = self.context.get("request")

        doctor = attrs.get(
            "doctor",
            getattr(self.instance, "doctor", None),
        )

        pharmacy = attrs.get(
            "pharmacy",
            getattr(self.instance, "pharmacy", None),
        )

        representative = attrs.get(
            "representative",
            getattr(self.instance, "representative", None),
        )

        is_periodic = attrs.get(
            "is_periodic",
            getattr(self.instance, "is_periodic", False),
        )

        recurrence_frequency = attrs.get(
            "recurrence_frequency",
            getattr(
                self.instance,
                "recurrence_frequency",
                Gift.RECURRENCE_NONE,
            ),
        )

        gift_date = attrs.get(
            "gift_date",
            getattr(self.instance, "gift_date", None),
        )

        if doctor and pharmacy:
            raise serializers.ValidationError(
                "A gift cannot belong to both a doctor and a pharmacy."
            )

        if not doctor and not pharmacy:
            raise serializers.ValidationError(
                "A gift must belong to either a doctor or a pharmacy."
            )

        if request:
            role = get_user_role_for_serializer(request.user)

            if role == "representative":
                representative = request.user.representative_profile
                attrs["representative"] = representative

            elif role == "manager":
                if not representative:
                    raise serializers.ValidationError(
                        {
                            "representative": (
                                "A representative is required."
                            )
                        }
                    )

                if not manager_can_access_representative(
                    request.user, representative
                ):
                    raise serializers.ValidationError(
                        {
                            "representative": (
                                "You can only select one of your "
                                "representatives."
                            )
                        }
                    )

        if not representative:
            raise serializers.ValidationError(
                {
                    "representative": (
                        "A representative is required."
                    )
                }
            )

        if doctor:
            if doctor.representative_id != representative.id:
                raise serializers.ValidationError(
                    {
                        "doctor": (
                            "This doctor is not assigned to "
                            "the selected representative."
                        )
                    }
                )

        if pharmacy:
            if pharmacy.representative_id != representative.id:
                raise serializers.ValidationError(
                    {
                        "pharmacy": (
                            "This pharmacy is not assigned to "
                            "the selected representative."
                        )
                    }
                )

        if is_periodic:
            if recurrence_frequency == Gift.RECURRENCE_NONE:
                raise serializers.ValidationError(
                    {
                        "recurrence_frequency": (
                            "Choose a recurrence frequency "
                            "for a periodic gift."
                        )
                    }
                )

            if not gift_date:
                raise serializers.ValidationError(
                    {
                        "gift_date": (
                            "A gift date is required."
                        )
                    }
                )

        else:
            attrs["recurrence_frequency"] = Gift.RECURRENCE_NONE
            attrs["next_reminder_date"] = None

        return attrs

    def calculate_next_reminder_date(
        self,
        gift_date,
        recurrence_frequency,
    ):
        return next_recurrence_date(gift_date, recurrence_frequency)

    def create(self, validated_data):
        is_periodic = validated_data.get(
            "is_periodic",
            False,
        )

        recurrence_frequency = validated_data.get(
            "recurrence_frequency",
            Gift.RECURRENCE_NONE,
        )

        gift_date = validated_data.get("gift_date")

        if is_periodic and gift_date:
            validated_data.setdefault("recurrence_series_id", uuid.uuid4())
            validated_data["next_reminder_date"] = (
                self.calculate_next_reminder_date(
                    gift_date,
                    recurrence_frequency,
                )
            )
        else:
            validated_data["recurrence_frequency"] = (
                Gift.RECURRENCE_NONE
            )
            validated_data["next_reminder_date"] = None

        return super().create(validated_data)

    @transaction.atomic
    def update(self, instance, validated_data):
        was_delivered = instance.delivered

        is_periodic = validated_data.get(
            "is_periodic",
            instance.is_periodic,
        )

        recurrence_frequency = validated_data.get(
            "recurrence_frequency",
            instance.recurrence_frequency,
        )

        gift_date = validated_data.get(
            "gift_date",
            instance.gift_date,
        )

        delivered = validated_data.get(
            "delivered",
             instance.delivered,
        )

        if instance.delivered and delivered is False:
            raise serializers.ValidationError(
                {"delivered": "Delivered gifts cannot be reverted."}
            )
        if instance.cancelled and delivered:
            raise serializers.ValidationError(
                {"delivered": "Restore a cancelled gift before delivering it."}
            )

        cancelled = validated_data.get("cancelled", instance.cancelled)
        if is_periodic and not delivered and not cancelled:
            if not instance.is_periodic and not instance.recurrence_series_id:
                validated_data["recurrence_series_id"] = uuid.uuid4()
            validated_data["next_reminder_date"] = (
                self.calculate_next_reminder_date(
                    gift_date,
                    recurrence_frequency,
                )
            )
        elif not is_periodic:
            validated_data["recurrence_frequency"] = (
                Gift.RECURRENCE_NONE
            )
            validated_data["next_reminder_date"] = None

        instance = super().update(
            instance,
            validated_data,
        )

        if (
            instance.is_periodic
            and not was_delivered
            and instance.delivered
        ):
            next_date = self.calculate_next_reminder_date(
                instance.gift_date,
                instance.recurrence_frequency,
            )

            Gift.objects.get_or_create(
                generated_from=instance,
                defaults={
                    "doctor": instance.doctor,
                    "pharmacy": instance.pharmacy,
                    "representative": instance.representative,
                    "gift_type": instance.gift_type,
                    "gift_date": next_date,
                    "is_periodic": True,
                    "recurrence_frequency": instance.recurrence_frequency,
                    "delivered": False,
                    "next_reminder_date": (
                        self.calculate_next_reminder_date(
                            next_date,
                            instance.recurrence_frequency,
                        )
                    ),
                    "notes": instance.notes,
                    "recurrence_series_id": instance.recurrence_series_id,
                },
            )

        return instance

class CustomerEventSerializer(serializers.ModelSerializer):
    doctor_name = serializers.CharField(
        source="doctor.name",
        read_only=True,
    )

    pharmacy_name = serializers.CharField(
        source="pharmacy.name",
        read_only=True,
    )

    representative_name = serializers.SerializerMethodField()
    customer_name = serializers.SerializerMethodField()
    customer_type = serializers.SerializerMethodField()

    event_type_display = serializers.CharField(
        source="get_event_type_display",
        read_only=True,
    )

    class Meta:
        model = CustomerEvent
        fields = [
            "id",
            "doctor",
            "doctor_name",
            "pharmacy",
            "pharmacy_name",
            "customer_name",
            "customer_type",
            "representative",
            "representative_name",
            "event_type",
            "event_type_display",
            "title",
            "event_date",
            "repeats_annually",
            "notify_manager",
            "notes",
            "created_at",
            "updated_at",
        ]

        read_only_fields = [
            "created_at",
            "updated_at",
        ]

    def get_representative_name(self, obj):
        if not obj.representative:
            return None

        user = obj.representative.user
        return user.get_full_name() or user.username

    def get_customer_name(self, obj):
        if obj.doctor:
            return obj.doctor.name

        if obj.pharmacy:
            return obj.pharmacy.name

        return None

    def get_customer_type(self, obj):
        if obj.doctor:
            return "doctor"

        if obj.pharmacy:
            return "pharmacy"

        return None

    def validate(self, attrs):
        request = self.context.get("request")

        doctor = attrs.get(
            "doctor",
            getattr(self.instance, "doctor", None),
        )

        pharmacy = attrs.get(
            "pharmacy",
            getattr(self.instance, "pharmacy", None),
        )

        representative = attrs.get(
            "representative",
            getattr(self.instance, "representative", None),
        )

        if doctor and pharmacy:
            raise serializers.ValidationError(
                "An event cannot belong to both a doctor and a pharmacy."
            )

        if not doctor and not pharmacy:
            raise serializers.ValidationError(
                "An event must belong to either a doctor or a pharmacy."
            )

        if request:
            role = get_user_role_for_serializer(request.user)

            if role == "representative":
                representative = request.user.representative_profile
                attrs["representative"] = representative

            elif role == "manager":
                if not representative:
                    raise serializers.ValidationError(
                        {
                            "representative": (
                                "A representative is required."
                            )
                        }
                    )

                if not manager_can_access_representative(
                    request.user, representative
                ):
                    raise serializers.ValidationError(
                        {
                            "representative": (
                                "You can only select one of your "
                                "representatives."
                            )
                        }
                    )

        if not representative:
            raise serializers.ValidationError(
                {
                    "representative": (
                        "A representative is required."
                    )
                }
            )

        if doctor:
            if doctor.representative_id != representative.id:
                raise serializers.ValidationError(
                    {
                        "doctor": (
                            "This doctor is not assigned to "
                            "the selected representative."
                        )
                    }
                )

        if pharmacy:
            if pharmacy.representative_id != representative.id:
                raise serializers.ValidationError(
                    {
                        "pharmacy": (
                            "This pharmacy is not assigned to "
                            "the selected representative."
                        )
                    }
                )

        return attrs    

class RepresentativeLeaveSerializer(serializers.ModelSerializer):
    representative = serializers.PrimaryKeyRelatedField(queryset=Representative.objects.all(), required=False)
    representative_name = serializers.SerializerMethodField()

    class Meta:
        model = RepresentativeLeave
        fields = ["id", "representative", "representative_name", "start_date", "end_date", "reason", "created_at", "updated_at"]
        read_only_fields = ["created_at", "updated_at"]

    def get_representative_name(self, obj):
        return obj.representative.user.get_full_name() or obj.representative.user.username

    def validate(self, attrs):
        request = self.context.get("request")
        start = attrs.get("start_date", getattr(self.instance, "start_date", None))
        end = attrs.get("end_date", getattr(self.instance, "end_date", None))
        if start and end and end < start:
            raise serializers.ValidationError({"end_date": "The leave end date cannot be before the start date."})
        if request and get_user_role_for_serializer(request.user) == "representative":
            attrs["representative"] = request.user.representative_profile
        return attrs

class NotificationSerializer(serializers.ModelSerializer):
    representative_name = serializers.SerializerMethodField()
    manager_name = serializers.SerializerMethodField()
    product_manager_name = serializers.SerializerMethodField()

    notification_type_display = serializers.CharField(
        source="get_notification_type_display",
        read_only=True,
    )

    recipient_type = serializers.SerializerMethodField()

    class Meta:
        model = Notification
        fields = [
            "id",
            "representative",
            "representative_name",
            "manager",
            "product_manager",
            "manager_name",
            "product_manager_name",
            "recipient_type",
            "notification_type",
            "notification_type_display",
            "title",
            "message",
            "event_date",
            "is_read",
            "created_at",
        ]

        read_only_fields = [
            "representative",
            "manager",
            "notification_type",
            "title",
            "message",
            "event_date",
            "created_at",
        ]

    def get_representative_name(self, obj):
        if not obj.representative:
            return None

        user = obj.representative.user
        return user.get_full_name() or user.username

    def get_manager_name(self, obj):
        if not obj.manager:
            return None

        user = obj.manager.user
        return user.get_full_name() or user.username

    def get_product_manager_name(self, obj):
        if not obj.product_manager:
            return None
        user = obj.product_manager.user
        return user.get_full_name() or user.username

    def get_recipient_type(self, obj):
        if obj.representative:
            return "representative"

        if obj.manager:
            return obj.manager.role

        if obj.product_manager:
            return "product_manager"

        return None


class PushDeviceRegistrationSerializer(serializers.ModelSerializer):
    firebase_installation_id = serializers.CharField(max_length=255)
    fcm_registration_token = serializers.CharField(
        allow_blank=True,
        allow_null=True,
        max_length=4096,
        required=False,
    )

    class Meta:
        model = PushDevice
        fields = [
            "firebase_installation_id",
            "fcm_registration_token",
            "platform",
        ]

    def validate_firebase_installation_id(self, value):
        value = value.strip()
        if not value:
            raise serializers.ValidationError("This field may not be blank.")
        return value

    def validate_fcm_registration_token(self, value):
        if value is None:
            return None
        return value.strip() or None


class PushDeviceUnregisterSerializer(serializers.Serializer):
    firebase_installation_id = serializers.CharField(max_length=255)

    def validate_firebase_installation_id(self, value):
        value = value.strip()
        if not value:
            raise serializers.ValidationError("This field may not be blank.")
        return value
