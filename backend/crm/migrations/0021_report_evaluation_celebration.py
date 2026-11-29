from django.conf import settings
from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("crm", "0020_unrated_customer_rating"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]

    operations = [
        migrations.AddField(
            model_name="visitreport",
            name="evaluation_rating",
            field=models.PositiveSmallIntegerField(blank=True, null=True),
        ),
        migrations.AddField(
            model_name="visitreport",
            name="evaluation_evaluator",
            field=models.ForeignKey(
                blank=True,
                null=True,
                on_delete=django.db.models.deletion.SET_NULL,
                related_name="evaluated_visit_reports",
                to=settings.AUTH_USER_MODEL,
            ),
        ),
        migrations.AddField(
            model_name="visitreport",
            name="evaluation_evaluated_at",
                field=models.DateTimeField(blank=True, null=True),
            ),
        migrations.AddConstraint(
            model_name="visitreport",
            constraint=models.CheckConstraint(
                condition=(
                    models.Q(evaluation_rating__isnull=True)
                    | models.Q(evaluation_rating__gte=1, evaluation_rating__lte=5)
                ),
                name="visit_report_evaluation_rating_range",
            ),
        ),
        migrations.CreateModel(
            name="ReportCelebration",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True,
                        primary_key=True,
                        serialize=False,
                        verbose_name="ID",
                    ),
                ),
                ("idempotency_key", models.CharField(blank=True, max_length=100, null=True, unique=True)),
                ("sent_at", models.DateTimeField(auto_now_add=True)),
                ("acknowledged_at", models.DateTimeField(blank=True, null=True)),
                (
                    "recipient",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.PROTECT,
                        related_name="report_celebrations",
                        to="crm.representative",
                    ),
                ),
                (
                    "report",
                    models.OneToOneField(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="celebration",
                        to="crm.visitreport",
                    ),
                ),
            ],
            options={"ordering": ["sent_at", "id"]},
        ),
    ]
