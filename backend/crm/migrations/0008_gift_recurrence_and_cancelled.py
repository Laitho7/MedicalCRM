from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("crm", "0007_pushdevice")]

    operations = [
        migrations.AddField(
            model_name="gift",
            name="cancelled",
            field=models.BooleanField(default=False),
        ),
        migrations.AlterField(
            model_name="gift",
            name="recurrence_frequency",
            field=models.CharField(
                choices=[
                    ("none", "Not Recurring"),
                    ("weekly", "Weekly"),
                    ("monthly", "Monthly"),
                    ("every_three_months", "Every Three Months"),
                    ("every_four_months", "Every 4 months"),
                    ("every_six_months", "Every 6 months"),
                    ("yearly", "Every year"),
                ],
                default="none",
                max_length=30,
            ),
        ),
    ]
