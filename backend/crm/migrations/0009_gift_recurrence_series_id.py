from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("crm", "0008_gift_recurrence_and_cancelled")]

    operations = [
        migrations.AddField(
            model_name="gift",
            name="recurrence_series_id",
            field=models.UUIDField(blank=True, editable=False, null=True),
        ),
    ]
