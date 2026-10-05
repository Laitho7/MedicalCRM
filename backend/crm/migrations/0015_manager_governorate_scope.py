from django.db import migrations, models
import django.db.models.deletion


def grant_kiara_governorate_scope(apps, schema_editor):
    Manager = apps.get_model("crm", "Manager")
    ManagerGovernorateScope = apps.get_model("crm", "ManagerGovernorateScope")
    Representative = apps.get_model("crm", "Representative")

    # Resolve the existing account by its stable profile name, and only when
    # that name identifies one active manager. No representative ownership is
    # changed by this data migration.
    managers = Manager.objects.filter(
        user__first_name="Kiara",
        user__last_name="Elias",
        role="manager",
        is_active=True,
    )
    if managers.count() != 1:
        return

    manager = managers.first()
    requested_governorates = ("Homs", "Aleppo", "Latakia", "Tartus")
    existing_governorates = set(
        Representative.objects.filter(
            governorate__in=requested_governorates,
        ).values_list("governorate", flat=True)
    )
    for governorate in requested_governorates:
        if governorate in existing_governorates:
            ManagerGovernorateScope.objects.get_or_create(
                manager=manager,
                governorate=governorate,
            )


def revoke_kiara_governorate_scope(apps, schema_editor):
    ManagerGovernorateScope = apps.get_model("crm", "ManagerGovernorateScope")
    ManagerGovernorateScope.objects.filter(
        manager__user__first_name="Kiara",
        manager__user__last_name="Elias",
        manager__role="manager",
        governorate__in=("Homs", "Aleppo", "Latakia", "Tartus"),
    ).delete()


class Migration(migrations.Migration):
    dependencies = [("crm", "0014_representative_governorate")]

    operations = [
        migrations.CreateModel(
            name="ManagerGovernorateScope",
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
                (
                    "governorate",
                    models.CharField(
                        choices=[
                            ("Damascus", "Damascus"),
                            ("Aleppo", "Aleppo"),
                            ("Latakia", "Latakia"),
                            ("Tartus", "Tartus"),
                            ("Homs", "Homs"),
                        ],
                        max_length=20,
                    ),
                ),
                (
                    "manager",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="governorate_scopes",
                        to="crm.manager",
                    ),
                ),
            ],
            options={
                "constraints": [
                    models.UniqueConstraint(
                        fields=("manager", "governorate"),
                        name="unique_manager_governorate_scope",
                    ),
                ],
            },
        ),
        migrations.RunPython(
            grant_kiara_governorate_scope,
            revoke_kiara_governorate_scope,
        ),
    ]
