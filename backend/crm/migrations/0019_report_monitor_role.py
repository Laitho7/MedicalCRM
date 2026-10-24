from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [
        ("crm", "0018_doctor_operational_status_and_more"),
    ]

    operations = [
        migrations.AlterField(
            model_name="manager",
            name="role",
            field=models.CharField(
                choices=[
                    ("manager", "Manager"),
                    ("general_manager", "General Manager"),
                    ("report_monitor", "Report Monitor"),
                ],
                default="manager",
                max_length=20,
            ),
        ),
    ]
