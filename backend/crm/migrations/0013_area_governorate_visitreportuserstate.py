from django.conf import settings
from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("crm", "0012_alter_area_name"),
    ]

    operations = [
        migrations.AddField(
            model_name="area",
            name="governorate",
            field=models.CharField(blank=True, max_length=255, null=True),
        ),
        migrations.CreateModel(
            name="VisitReportUserState",
            fields=[
                ("id", models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name="ID")),
                ("is_read", models.BooleanField(default=False)),
                ("is_bookmarked", models.BooleanField(default=False)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("report", models.ForeignKey(on_delete=django.db.models.deletion.CASCADE, related_name="user_states", to="crm.visitreport")),
                ("user", models.ForeignKey(on_delete=django.db.models.deletion.CASCADE, related_name="visit_report_states", to=settings.AUTH_USER_MODEL)),
            ],
            options={
                "constraints": [models.UniqueConstraint(fields=("report", "user"), name="unique_visit_report_user_state")],
            },
        ),
    ]
