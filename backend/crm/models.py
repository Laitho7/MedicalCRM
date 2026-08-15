from django.contrib.auth.models import User
from django.core.exceptions import ValidationError
from django.db import models


# =========================================================
# Shared choices
# =========================================================

RATING_CHOICES = [
    ("A+", "A+"),
    ("A", "A"),
    ("B", "B"),
    ("C", "C"),
]


# =========================================================
# Area
# =========================================================

class Area(models.Model):
    name = models.CharField(max_length=100, unique=True)
    notes = models.TextField(blank=True, null=True)

    def __str__(self):
        return self.name


# =========================================================
# Managers
# =========================================================

class Manager(models.Model):
    ROLE_MANAGER = "manager"
    ROLE_GENERAL_MANAGER = "general_manager"

    ROLE_CHOICES = [
        (ROLE_MANAGER, "Manager"),
        (ROLE_GENERAL_MANAGER, "General Manager"),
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


# =========================================================
# Representatives
# =========================================================

class Representative(models.Model):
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

    def __str__(self):
        return self.user.get_full_name() or self.user.username


# =========================================================
# Doctors
# =========================================================

class Doctor(models.Model):
    representative = models.ForeignKey(
        Representative,
        on_delete=models.SET_NULL,
        related_name="doctors",
        null=True,
        blank=True,
    )

    name = models.CharField(max_length=150)

    rating = models.CharField(
        max_length=2,
        choices=RATING_CHOICES,
        default="B",
    )

    area = models.ForeignKey(
        Area,
        on_delete=models.SET_NULL,
        related_name="doctors",
        null=True,
        blank=True,
    )

    nearest_pharmacy = models.CharField(
        max_length=150,
        blank=True,
        null=True,
    )

    is_supportive = models.BooleanField(default=False)

    interested_in_social_media = models.BooleanField(default=False)

    not_supportive_reason = models.TextField(
        blank=True,
        null=True,
    )

    notes = models.TextField(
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
        max_length=30,
        blank=True,
        null=True,
    )

    rating = models.CharField(
        max_length=2,
        choices=RATING_CHOICES,
        default="B",
    )

    area = models.ForeignKey(
        Area,
        on_delete=models.SET_NULL,
        related_name="pharmacies",
        null=True,
        blank=True,
    )

    is_supportive = models.BooleanField(default=False)

    interested_in_social_media = models.BooleanField(default=False)

    not_supportive_reason = models.TextField(
        blank=True,
        null=True,
    )

    notes = models.TextField(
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

    visit_rating = models.CharField(
        max_length=2,
        choices=RATING_CHOICES,
        default="B",
    )

    notes = models.TextField(
        blank=True,
        null=True,
    )

    is_draft = models.BooleanField(default=False)

    created_at = models.DateTimeField(auto_now_add=True)

    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.CheckConstraint(
                condition=(
                    models.Q(doctor__isnull=False, pharmacy__isnull=True)
                    | models.Q(doctor__isnull=True, pharmacy__isnull=False)
                ),
                name="visit_report_exactly_one_customer",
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


# =========================================================
# Gifts and recurring gifts
# =========================================================

class Gift(models.Model):
    RECURRENCE_NONE = "none"
    RECURRENCE_WEEKLY = "weekly"
    RECURRENCE_MONTHLY = "monthly"
    RECURRENCE_EVERY_THREE_MONTHS = "every_three_months"

    RECURRENCE_CHOICES = [
        (RECURRENCE_NONE, "Not Recurring"),
        (RECURRENCE_WEEKLY, "Weekly"),
        (RECURRENCE_MONTHLY, "Monthly"),
        (
            RECURRENCE_EVERY_THREE_MONTHS,
            "Every Three Months",
        ),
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

    next_reminder_date = models.DateField(
        blank=True,
        null=True,
    )

    delivered = models.BooleanField(default=False)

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
    EVENT_OTHER = "other"

    EVENT_TYPE_CHOICES = [
        (EVENT_BIRTHDAY, "Birthday"),
        (EVENT_PRIVATE, "Private Event"),
        (EVENT_OTHER, "Other"),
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
        default=EVENT_OTHER,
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
    STATUS_PENDING = "pending"
    STATUS_APPROVED = "approved"
    STATUS_REJECTED = "rejected"

    STATUS_CHOICES = [
        (STATUS_PENDING, "Pending"),
        (STATUS_APPROVED, "Approved"),
        (STATUS_REJECTED, "Rejected"),
    ]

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

    status = models.CharField(
        max_length=20,
        choices=STATUS_CHOICES,
        default=STATUS_PENDING,
    )

    manager_notes = models.TextField(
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

    is_read = models.BooleanField(default=False)

    created_at = models.DateTimeField(auto_now_add=True)

    def clean(self):
        if not self.representative and not self.manager:
            raise ValidationError(
                "A notification must have a representative or manager."
            )

    def __str__(self):
        return self.title
