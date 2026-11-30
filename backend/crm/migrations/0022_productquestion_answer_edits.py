from django.conf import settings
from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("crm", "0021_report_evaluation_celebration"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]
    operations = [
        # Keep a database default so the old release can still insert questions
        # during a schema-first rollout (and after an application rollback).
        migrations.AddField(model_name="productquestion", name="answer_version", field=models.PositiveIntegerField(default=0, db_default=0)),
        migrations.AddField(model_name="productquestion", name="answer_edited_at", field=models.DateTimeField(null=True, blank=True)),
        migrations.AddField(model_name="productquestion", name="answer_editor", field=models.ForeignKey(null=True, blank=True, on_delete=django.db.models.deletion.SET_NULL, related_name="edited_product_answers", to=settings.AUTH_USER_MODEL)),
    ]
