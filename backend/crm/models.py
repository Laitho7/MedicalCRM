from django.contrib.auth.models import User
from django.core.exceptions import ValidationError
from django.db import models


# =========================================================
# Shared choices
# =========================================================

RATING_UNRATED = "UNRATED"

RATING_CHOICES = [
    ("A+", "A+"),
    ("A", "A"),
    ("B", "B"),
    ("C", "C"),
    (RATING_UNRATED, "Unrated"),
]

OPERATIONAL_STATUS_ACTIVE = "ACTIVE"
OPERATIONAL_STATUS_CLOSED = "CLOSED"
OPERATIONAL_STATUS_INACTIVE_TRAVELLED = "INACTIVE_TRAVELLED"
OPERATIONAL_STATUS_AWAITING_NEW_LOCATION = "AWAITING_NEW_LOCATION"
OPERATIONAL_STATUS_DECEASED = "DECEASED"

OPERATIONAL_STATUS_CHOICES = [
    (OPERATIONAL_STATUS_ACTIVE, "Active"),
    (OPERATIONAL_STATUS_CLOSED, "Closed"),
    (OPERATIONAL_STATUS_INACTIVE_TRAVELLED, "Inactive – travelled"),
    (OPERATIONAL_STATUS_AWAITING_NEW_LOCATION, "Awaiting new location"),
    (OPERATIONAL_STATUS_DECEASED, "Deceased"),
]

CUSTOMER_PHONE_MAX_LENGTH = 50

GOVERNORATE_CHOICES = [
    ("Damascus", "Damascus"),
    ("Aleppo", "Aleppo"),
    ("Latakia", "Latakia"),
    ("Tartus", "Tartus"),
    ("Homs", "Homs"),
]


# =========================================================
# Area
# =========================================================

class Area(models.Model):
    name = models.CharField(max_length=255, unique=True)
    # Optional until existing free-form area names are explicitly mapped.
    governorate = models.CharField(max_length=255, blank=True, null=True)

    def __str__(self):
        return self.name


# =========================================================
# Managers
# =========================================================

class Manager(models.Model):
    ROLE_MANAGER = "manager"
    ROLE_GENERAL_MANAGER = "general_manager"
    ROLE_REPORT_MONITOR = "report_monitor"

    ROLE_CHOICES = [
        (ROLE_MANAGER, "Manager"),
        (ROLE_GENERAL_MANAGER, "General Manager"),
        (ROLE_REPORT_MONITOR, "Report Monitor"),
    ]

    user = models.OneToOneField(
        User,
        on_delete=models.CASCADE,
        related_name="manager_profile",
    )

    role = models.CharField(
        max_length=20,
        choices=ROLE_CHOICES,
        default=ROLE_MANAGER,
    )

    phone = models.CharField(
        max_length=30,
        blank=True,
        null=True,
    )

    is_active = models.BooleanField(default=True)

    def __str__(self):
        name = self.user.get_full_name() or self.user.username
        return f"{name} - {self.get_role_display()}"

    @property
    def is_general_manager(self):
        return self.role == self.ROLE_GENERAL_MANAGER

    @property
    def is_report_monitor(self):
        return self.role == self.ROLE_REPORT_MONITOR


class ManagerGovernorateScope(models.Model):
    """Additional governorate visibility for a manager, without changing ownership."""

    manager = models.ForeignKey(
        Manager,
        on_delete=models.CASCADE,
        related_name="governorate_scopes",
    )
    governorate = models.CharField(max_length=20, choices=GOVERNORATE_CHOICES)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["manager", "governorate"],
                name="unique_manager_governorate_scope",
            ),
        ]


# =========================================================
# Representatives
# =========================================================

class Representative(models.Model):
    GOVERNORATE_DAMASCUS = "Damascus"
    GOVERNORATE_ALEPPO = "Aleppo"
    GOVERNORATE_LATakia = "Latakia"
    GOVERNORATE_TARTUS = "Tartus"
    GOVERNORATE_HOMS = "Homs"

    GOVERNORATE_CHOICES = GOVERNORATE_CHOICES

    user = models.OneToOneField(
        User,
        on_delete=models.CASCADE,
        related_name="representative_profile",
    )

    manager = models.ForeignKey(
        Manager,
        on_delete=models.SET_NULL,
        related_name="representatives",
        null=True,
        blank=True,
    )

    area = models.ForeignKey(
        Area,
        on_delete=models.SET_NULL,
        related_name="representatives",
        null=True,
        blank=True,
    )

    phone = models.CharField(
        max_length=30,
        blank=True,
        null=True,
    )

    is_active = models.BooleanField(default=True)

    governorate = models.CharField(
        max_length=20,
        choices=GOVERNORATE_CHOICES,
        blank=True,
        null=True,
    )

    def __str__(self):
        return self.user.get_full_name() or self.user.username


# =========================================================
# Doctors
# =========================================================

class DoctorProfile(models.Model):
    """Shared identity for a doctor who has multiple operational locations."""
    name = models.CharField(max_length=150)
    specialty = models.CharField(max_length=150, blank=True, null=True)
    phone = models.CharField(max_length=CUSTOMER_PHONE_MAX_LENGTH, blank=True, null=True)
    contact_information = models.TextField(blank=True, null=True)
    rating = models.CharField(max_length=7, choices=RATING_CHOICES, blank=True, null=True)
    feedback = models.TextField(blank=True, null=True)
    notes = models.TextField(blank=True, null=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    def __str__(self):
        return self.name


class DoctorProfileRelationship(models.Model):
    RELATION_CHOICES = [
        ("parent", "Parent"), ("child", "Child"), ("spouse", "Spouse"),
        ("sibling", "Sibling"), ("colleague_partner", "Colleague/Partner"),
        ("professional_referral", "Professional Referral"), ("other", "Other"),
    ]
    profile = models.ForeignKey(DoctorProfile, on_delete=models.CASCADE, related_name="relationships")
    related_profile = models.ForeignKey(DoctorProfile, on_delete=models.CASCADE, related_name="inverse_relationships")
    relation_type = models.CharField(max_length=30, choices=RELATION_CHOICES)
    note = models.TextField(blank=True, null=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [
            models.CheckConstraint(condition=~models.Q(profile=models.F("related_profile")), name="doctor_profile_relationship_not_self"),
            models.UniqueConstraint(fields=["profile", "related_profile"], name="unique_doctor_profile_relationship"),
        ]

class Doctor(models.Model):
    doctor_profile = models.ForeignKey(
        DoctorProfile, on_delete=models.SET_NULL, related_name="locations", null=True, blank=True
    )
    representative = models.ForeignKey(
        Representative,
        on_delete=models.SET_NULL,
        related_name="doctors",
        null=True,
        blank=True,
    )

    name = models.CharField(max_length=150)
    specialty = models.CharField(max_length=150, blank=True, null=True)
    phone = models.CharField(max_length=CUSTOMER_PHONE_MAX_LENGTH, blank=True, null=True)
    address = models.TextField(blank=True, null=True)
    clinic_hours = models.TextField(blank=True, null=True)
    location_notes = models.TextField(blank=True, null=True)

    rating = models.CharField(
        max_length=7,
        choices=RATING_CHOICES,
        default="B",
    )

    operational_status = models.CharField(
        max_length=32,
        choices=OPERATIONAL_STATUS_CHOICES,
        default=OPERATIONAL_STATUS_ACTIVE,
    )
    operational_status_note = models.TextField(blank=True, null=True)

    area = models.ForeignKey(
        Area,
        on_delete=models.SET_NULL,
        related_name="doctors",
        null=True,
        blank=True,
    )

    nearest_pharmacy = models.ForeignKey(
        "Pharmacy",
        on_delete=models.SET_NULL,
        related_name="nearby_doctors",
        blank=True,
        null=True,
    )

    related_pharmacies = models.ManyToManyField(
        "Pharmacy",
        related_name="related_doctors",
        blank=True,
    )

    is_supportive = models.BooleanField(default=None, null=True)

    interested_in_social_media = models.BooleanField(default=False)

    not_supportive_reason = models.TextField(
        blank=True,
        null=True,
    )

    def __str__(self):
        return self.name


# =========================================================
# Pharmacies
# =========================================================

class Pharmacy(models.Model):
    representative = models.ForeignKey(
        Representative,
        on_delete=models.SET_NULL,
        related_name="pharmacies",
        null=True,
        blank=True,
    )

    name = models.CharField(max_length=150)

    pharmacist_name = models.CharField(
        max_length=150,
        blank=True,
        null=True,
    )

    phone = models.CharField(
        max_length=CUSTOMER_PHONE_MAX_LENGTH,
        blank=True,
        null=True,
    )

    rating = models.CharField(
        max_length=7,
        choices=RATING_CHOICES,
        default="B",
    )

    operational_status = models.CharField(
        max_length=32,
        choices=OPERATIONAL_STATUS_CHOICES,
        default=OPERATIONAL_STATUS_ACTIVE,
    )
    operational_status_note = models.TextField(blank=True, null=True)

    area = models.ForeignKey(
        Area,
        on_delete=models.SET_NULL,
        related_name="pharmacies",
        null=True,
        blank=True,
    )
    address = models.TextField(blank=True, null=True)

    is_supportive = models.BooleanField(default=None, null=True)

    interested_in_social_media = models.BooleanField(default=False)

    not_supportive_reason = models.TextField(
        blank=True,
        null=True,
    )

    def __str__(self):
        return self.name


# =========================================================
# Visit reports and drafts
# =========================================================

class VisitReport(models.Model):
    doctor = models.ForeignKey(
        Doctor,
        on_delete=models.CASCADE,
        related_name="visits",
        null=True,
        blank=True,
    )

    pharmacy = models.ForeignKey(
        Pharmacy,
        on_delete=models.CASCADE,
        related_name="visits",
        null=True,
        blank=True,
    )

    representative = models.ForeignKey(
        Representative,
        on_delete=models.SET_NULL,
        related_name="visit_reports",
        null=True,
        blank=True,
    )

    visit_date = models.DateField()

    report = models.TextField()

    is_draft = models.BooleanField(default=False)

    created_at = models.DateTimeField(auto_now_add=True)

    updated_at = models.DateTimeField(auto_now=True)

    evaluation_rating = models.PositiveSmallIntegerField(
        null=True,
        blank=True,
    )

    evaluation_evaluator = models.ForeignKey(
        User,
        on_delete=models.SET_NULL,
        related_name="evaluated_visit_reports",
        null=True,
        blank=True,
    )

    evaluation_evaluated_at = models.DateTimeField(
        null=True,
        blank=True,
    )

    class Meta:
        constraints = [
            models.CheckConstraint(
                condition=(
                    models.Q(doctor__isnull=False, pharmacy__isnull=True)
                    | models.Q(doctor__isnull=True, pharmacy__isnull=False)
                ),
                name="visit_report_exactly_one_customer",
            ),
            models.CheckConstraint(
                condition=(
                    models.Q(evaluation_rating__isnull=True)
                    | models.Q(evaluation_rating__gte=1, evaluation_rating__lte=5)
                ),
                name="visit_report_evaluation_rating_range",
            ),
        ]

    def clean(self):
        if self.doctor and self.pharmacy:
            raise ValidationError(
                "A report cannot belong to both a doctor and a pharmacy."
            )

        if not self.doctor and not self.pharmacy:
            raise ValidationError(
                "A report must belong to either a doctor or a pharmacy."
            )

    def __str__(self):
        customer_name = (
            self.doctor.name
            if self.doctor
            else self.pharmacy.name
        )

        report_type = "Draft" if self.is_draft else "Report"

        return f"{report_type}: {customer_name} - {self.visit_date}"


class ReportCelebration(models.Model):
    report = models.OneToOneField(
        VisitReport,
        on_delete=models.CASCADE,
        related_name="celebration",
    )

    recipient = models.ForeignKey(
        Representative,
        on_delete=models.PROTECT,
        related_name="report_celebrations",
    )

    idempotency_key = models.CharField(
        max_length=100,
        null=True,
        blank=True,
        unique=True,
    )

    sent_at = models.DateTimeField(auto_now_add=True)
    acknowledged_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["sent_at", "id"]


class VisitReportUserState(models.Model):
    report = models.ForeignKey(
        VisitReport,
        on_delete=models.CASCADE,
        related_name="user_states",
    )
    user = models.ForeignKey(
        User,
        on_delete=models.CASCADE,
        related_name="visit_report_states",
    )
    is_read = models.BooleanField(default=False)
    is_bookmarked = models.BooleanField(default=False)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["report", "user"],
                name="unique_visit_report_user_state",
            ),
        ]


# =========================================================
# Gifts and recurring gifts
# =========================================================

class Gift(models.Model):
    RECURRENCE_NONE = "none"
    RECURRENCE_WEEKLY = "weekly"
    RECURRENCE_MONTHLY = "monthly"
    RECURRENCE_EVERY_THREE_MONTHS = "every_three_months"
    RECURRENCE_EVERY_FOUR_MONTHS = "every_four_months"
    RECURRENCE_EVERY_SIX_MONTHS = "every_six_months"
    RECURRENCE_YEARLY = "yearly"

    RECURRENCE_CHOICES = [
        (RECURRENCE_NONE, "Not Recurring"),
        (RECURRENCE_WEEKLY, "Weekly"),
        (RECURRENCE_MONTHLY, "Monthly"),
        (
            RECURRENCE_EVERY_THREE_MONTHS,
            "Every Three Months",
        ),
        (RECURRENCE_EVERY_FOUR_MONTHS, "Every 4 months"),
        (RECURRENCE_EVERY_SIX_MONTHS, "Every 6 months"),
        (RECURRENCE_YEARLY, "Every year"),
    ]

    doctor = models.ForeignKey(
        Doctor,
        on_delete=models.CASCADE,
        related_name="gifts",
        null=True,
        blank=True,
    )

    pharmacy = models.ForeignKey(
        Pharmacy,
        on_delete=models.CASCADE,
        related_name="gifts",
        null=True,
        blank=True,
    )

    representative = models.ForeignKey(
        Representative,
        on_delete=models.SET_NULL,
        related_name="gifts",
        null=True,
        blank=True,
    )

    gift_type = models.CharField(max_length=150)

    gift_date = models.DateField()

    is_periodic = models.BooleanField(default=False)

    recurrence_frequency = models.CharField(
        max_length=30,
        choices=RECURRENCE_CHOICES,
        default=RECURRENCE_NONE,
    )

    generated_from = models.OneToOneField(
        "self",
        on_delete=models.SET_NULL,
        related_name="generated_occurrence",
        null=True,
        blank=True,
    )

    next_reminder_date = models.DateField(
        blank=True,
        null=True,
    )

    delivered = models.BooleanField(default=False)

    cancelled = models.BooleanField(default=False)

    recurrence_series_id = models.UUIDField(null=True, blank=True, editable=False)

    notes = models.TextField(
        blank=True,
        null=True,
    )

    created_at = models.DateTimeField(auto_now_add=True)

    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.CheckConstraint(
                condition=(
                    models.Q(doctor__isnull=False, pharmacy__isnull=True)
                    | models.Q(doctor__isnull=True, pharmacy__isnull=False)
                ),
                name="gift_exactly_one_customer",
            ),
        ]

    def clean(self):
        if self.doctor and self.pharmacy:
            raise ValidationError(
                "A gift cannot belong to both a doctor and a pharmacy."
            )

        if not self.doctor and not self.pharmacy:
            raise ValidationError(
                "A gift must belong to either a doctor or a pharmacy."
            )

    def __str__(self):
        customer_name = (
            self.doctor.name
            if self.doctor
            else self.pharmacy.name
        )

        return f"{self.gift_type} - {customer_name}"


# =========================================================
# Birthdays and private events
# =========================================================

class CustomerEvent(models.Model):
    EVENT_BIRTHDAY = "birthday"
    EVENT_PRIVATE = "private_event"

    EVENT_TYPE_CHOICES = [
        (EVENT_BIRTHDAY, "Birthday"),
        (EVENT_PRIVATE, "Private Event"),
    ]

    doctor = models.ForeignKey(
        Doctor,
        on_delete=models.CASCADE,
        related_name="events",
        null=True,
        blank=True,
    )

    pharmacy = models.ForeignKey(
        Pharmacy,
        on_delete=models.CASCADE,
        related_name="events",
        null=True,
        blank=True,
    )

    representative = models.ForeignKey(
        Representative,
        on_delete=models.SET_NULL,
        related_name="customer_events",
        null=True,
        blank=True,
    )

    event_type = models.CharField(
        max_length=20,
        choices=EVENT_TYPE_CHOICES,
        default=EVENT_PRIVATE,
    )

    title = models.CharField(max_length=150)

    event_date = models.DateField()

    repeats_annually = models.BooleanField(default=True)

    notify_manager = models.BooleanField(default=True)

    notes = models.TextField(
        blank=True,
        null=True,
    )

    created_at = models.DateTimeField(auto_now_add=True)

    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.CheckConstraint(
                condition=(
                    models.Q(doctor__isnull=False, pharmacy__isnull=True)
                    | models.Q(doctor__isnull=True, pharmacy__isnull=False)
                ),
                name="customer_event_exactly_one_customer",
            ),
        ]

    def clean(self):
        if self.doctor and self.pharmacy:
            raise ValidationError(
                "An event cannot belong to both a doctor and a pharmacy."
            )

        if not self.doctor and not self.pharmacy:
            raise ValidationError(
                "An event must belong to either a doctor or a pharmacy."
            )

    def __str__(self):
        customer_name = (
            self.doctor.name
            if self.doctor
            else self.pharmacy.name
        )

        return f"{self.title} - {customer_name}"


# =========================================================
# Representative leave
# =========================================================

class RepresentativeLeave(models.Model):
    representative = models.ForeignKey(
        Representative,
        on_delete=models.CASCADE,
        related_name="leaves",
    )

    start_date = models.DateField()

    end_date = models.DateField()

    reason = models.TextField(
        blank=True,
        null=True,
    )

    created_at = models.DateTimeField(auto_now_add=True)

    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.CheckConstraint(
                condition=models.Q(end_date__gte=models.F("start_date")),
                name="leave_end_on_or_after_start",
            ),
        ]

    def clean(self):
        if self.end_date < self.start_date:
            raise ValidationError(
                "The leave end date cannot be before the start date."
            )

    def __str__(self):
        return (
            f"{self.representative} - "
            f"{self.start_date} to {self.end_date}"
        )


# =========================================================
# Notifications
# =========================================================

class Notification(models.Model):
    TYPE_GIFT = "gift"
    TYPE_RECURRING_GIFT = "recurring_gift"
    TYPE_BIRTHDAY = "birthday"
    TYPE_PRIVATE_EVENT = "private_event"
    TYPE_REPORT = "report"
    TYPE_LEAVE = "leave"
    TYPE_OTHER = "other"

    TYPE_CHOICES = [
        (TYPE_GIFT, "Gift"),
        (TYPE_RECURRING_GIFT, "Recurring Gift"),
        (TYPE_BIRTHDAY, "Birthday"),
        (TYPE_PRIVATE_EVENT, "Private Event"),
        (TYPE_REPORT, "Report"),
        (TYPE_LEAVE, "Leave"),
        (TYPE_OTHER, "Other"),
    ]

    representative = models.ForeignKey(
        Representative,
        on_delete=models.CASCADE,
        related_name="notifications",
        null=True,
        blank=True,
    )

    manager = models.ForeignKey(
        Manager,
        on_delete=models.CASCADE,
        related_name="notifications",
        null=True,
        blank=True,
    )

    product_manager = models.ForeignKey(
        "ProductManager", on_delete=models.CASCADE, related_name="notifications", null=True, blank=True
    )

    notification_type = models.CharField(
        max_length=30,
        choices=TYPE_CHOICES,
        default=TYPE_OTHER,
    )

    title = models.CharField(max_length=200)

    message = models.TextField()

    event_date = models.DateField(
        blank=True,
        null=True,
    )

    source_key = models.CharField(
        max_length=255,
        null=True,
        blank=True,
        db_index=True,
    )

    is_read = models.BooleanField(default=False)

    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["representative", "source_key"],
                condition=models.Q(
                    representative__isnull=False,
                    source_key__isnull=False,
                ),
                name="notification_unique_rep_source",
            ),
            models.UniqueConstraint(
                fields=["manager", "source_key"],
                condition=models.Q(
                    manager__isnull=False,
                    source_key__isnull=False,
                ),
                name="notification_unique_manager_source",
            ),
            models.UniqueConstraint(
                fields=["product_manager", "source_key"],
                condition=models.Q(product_manager__isnull=False, source_key__isnull=False),
                name="notification_unique_product_manager_source",
            ),
        ]

    def clean(self):
        if not self.representative and not self.manager and not self.product_manager:
            raise ValidationError(
                "A notification must have a representative or manager."
            )

    def __str__(self):
        return self.title


class ProductManager(models.Model):
    user = models.OneToOneField(User, on_delete=models.CASCADE, related_name="product_manager_profile")
    is_active = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return self.user.get_full_name() or self.user.username


class ProductQuestion(models.Model):
    STATUS_OPEN = "open"
    STATUS_ANSWERED = "answered"
    STATUS_CHOICES = [(STATUS_OPEN, "Open"), (STATUS_ANSWERED, "Answered")]
    report = models.ForeignKey(VisitReport, on_delete=models.CASCADE, related_name="product_questions")
    asking_representative = models.ForeignKey(Representative, on_delete=models.CASCADE, related_name="product_questions")
    assigned_product_manager = models.ForeignKey(ProductManager, on_delete=models.PROTECT, related_name="questions")
    question_text = models.TextField()
    answer_text = models.TextField(blank=True, null=True)
    status = models.CharField(max_length=20, choices=STATUS_CHOICES, default=STATUS_OPEN)
    created_at = models.DateTimeField(auto_now_add=True)
    answered_at = models.DateTimeField(null=True, blank=True)
    answer_version = models.PositiveIntegerField(default=0, db_default=0)
    answer_edited_at = models.DateTimeField(null=True, blank=True)
    answer_editor = models.ForeignKey(User, null=True, blank=True, on_delete=models.SET_NULL, related_name="edited_product_answers")

    @property
    def sender_display_name(self):
        user = self.asking_representative.user
        return user.get_full_name().strip() or user.username or "Unknown representative"

    class Meta:
        ordering = ["-created_at"]


class PushDevice(models.Model):
    PLATFORM_ANDROID = "android"
    PLATFORM_IOS = "ios"
    PLATFORM_WEB = "web"
    PLATFORM_CHOICES = [
        (PLATFORM_ANDROID, "Android"),
        (PLATFORM_IOS, "iOS"),
        (PLATFORM_WEB, "Web"),
    ]

    user = models.ForeignKey(
        User,
        on_delete=models.CASCADE,
        related_name="push_devices",
    )
    firebase_installation_id = models.CharField(max_length=255, unique=True)
    fcm_registration_token = models.TextField(null=True, blank=True)
    platform = models.CharField(max_length=20, choices=PLATFORM_CHOICES)
    is_active = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
    last_seen_at = models.DateTimeField()

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["fcm_registration_token"],
                condition=models.Q(fcm_registration_token__isnull=False),
                name="push_device_unique_nonnull_token",
            ),
        ]

    def __str__(self):
        return f"{self.user} - {self.platform}"
