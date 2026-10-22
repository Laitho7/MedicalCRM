from django.db import migrations, models


class Migration(migrations.Migration):

    dependencies = [
        ('crm', '0017_doctorprofile_productquestion_doctor_clinic_hours_and_more'),
    ]

    operations = [
        migrations.AddField(
            model_name='doctor',
            name='operational_status',
            field=models.CharField(choices=[('ACTIVE', 'Active'), ('CLOSED', 'Closed'), ('INACTIVE_TRAVELLED', 'Inactive – travelled'), ('AWAITING_NEW_LOCATION', 'Awaiting new location'), ('DECEASED', 'Deceased')], default='ACTIVE', max_length=32),
        ),
        migrations.AddField(
            model_name='doctor',
            name='operational_status_note',
            field=models.TextField(blank=True, null=True),
        ),
        migrations.AddField(
            model_name='pharmacy',
            name='operational_status',
            field=models.CharField(choices=[('ACTIVE', 'Active'), ('CLOSED', 'Closed'), ('INACTIVE_TRAVELLED', 'Inactive – travelled'), ('AWAITING_NEW_LOCATION', 'Awaiting new location'), ('DECEASED', 'Deceased')], default='ACTIVE', max_length=32),
        ),
        migrations.AddField(
            model_name='pharmacy',
            name='operational_status_note',
            field=models.TextField(blank=True, null=True),
        ),
    ]
