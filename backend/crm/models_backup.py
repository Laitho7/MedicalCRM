from django.db import models
from django.contrib.auth.models import User


class Area(models.Model):
    name = models.CharField(max_length=100, unique=True)
    notes = models.TextField(blank=True, null=True)

    def __str__(self):
        return self.name


class Representative(models.Model):
    user = models.OneToOneField(User, on_delete=models.CASCADE)
    area = models.ForeignKey(Area, on_delete=models.SET_NULL, null=True, blank=True)
    phone = models.CharField(max_length=30, blank=True, null=True)

    def __str__(self):
        return self.user.get_full_name() or self.user.username


class Doctor(models.Model):
    representative = models.ForeignKey(Representative, on_delete=models.SET_NULL, null=True, blank=True)
    name = models.CharField(max_length=150)
    rating = models.PositiveSmallIntegerField(default=3)
    area = models.ForeignKey(Area, on_delete=models.SET_NULL, null=True, blank=True)
    nearest_pharmacy = models.CharField(max_length=150, blank=True, null=True)
    is_supportive = models.BooleanField(default=False)
    interested_in_social_media = models.BooleanField(default=False)
    not_supportive_reason = models.TextField(blank=True, null=True)
    notes = models.TextField(blank=True, null=True)

    def __str__(self):
        return self.name


class VisitReport(models.Model):
    doctor = models.ForeignKey(Doctor, on_delete=models.CASCADE, related_name='visits')
    representative = models.ForeignKey(Representative, on_delete=models.SET_NULL, null=True, blank=True)
    visit_date = models.DateField()
    report = models.TextField()
    visit_rating = models.PositiveSmallIntegerField(default=3)
    notes = models.TextField(blank=True, null=True)

    def __str__(self):
        return f"{self.doctor.name} - {self.visit_date}"


class Gift(models.Model):
    doctor = models.ForeignKey(Doctor, on_delete=models.CASCADE, related_name='gifts')
    representative = models.ForeignKey(Representative, on_delete=models.SET_NULL, null=True, blank=True)
    gift_type = models.CharField(max_length=150)
    gift_date = models.DateField()
    is_periodic = models.BooleanField(default=True)
    next_reminder_date = models.DateField(blank=True, null=True)
    delivered = models.BooleanField(default=True)
    notes = models.TextField(blank=True, null=True)

    def __str__(self):
        return f"{self.gift_type} - {self.doctor.name}"