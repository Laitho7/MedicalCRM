from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("crm", "0019_report_monitor_role")]

    operations = [
        migrations.AlterField(
            model_name="doctorprofile",
            name="rating",
            field=models.CharField(
                blank=True,
                choices=[("A+", "A+"), ("A", "A"), ("B", "B"), ("C", "C"), ("UNRATED", "Unrated")],
                max_length=7,
                null=True,
            ),
        ),
        migrations.AlterField(
            model_name="doctor",
            name="rating",
            field=models.CharField(
                choices=[("A+", "A+"), ("A", "A"), ("B", "B"), ("C", "C"), ("UNRATED", "Unrated")],
                default="B",
                max_length=7,
            ),
        ),
        migrations.AlterField(
            model_name="pharmacy",
            name="rating",
            field=models.CharField(
                choices=[("A+", "A+"), ("A", "A"), ("B", "B"), ("C", "C"), ("UNRATED", "Unrated")],
                default="B",
                max_length=7,
            ),
        ),
    ]
