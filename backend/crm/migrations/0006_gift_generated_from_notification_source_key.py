import django.db.models.deletion
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [
        ("crm", "0005_data_contract_v1"),
    ]

    operations = [
        migrations.AddField(
            model_name="gift",
            name="generated_from",
            field=models.OneToOneField(
                blank=True,
                null=True,
                on_delete=django.db.models.deletion.SET_NULL,
                related_name="generated_occurrence",
                to="crm.gift",
            ),
        ),
        migrations.AddField(
            model_name="notification",
            name="source_key",
            field=models.CharField(
                blank=True,
                db_index=True,
                max_length=255,
                null=True,
            ),
        ),
        migrations.AddConstraint(
            model_name="notification",
            constraint=models.UniqueConstraint(
                condition=models.Q(
                    representative__isnull=False,
                    source_key__isnull=False,
                ),
                fields=("representative", "source_key"),
                name="notification_unique_rep_source",
            ),
        ),
        migrations.AddConstraint(
            model_name="notification",
            constraint=models.UniqueConstraint(
                condition=models.Q(
                    manager__isnull=False,
                    source_key__isnull=False,
                ),
                fields=("manager", "source_key"),
                name="notification_unique_manager_source",
            ),
        ),
    ]
