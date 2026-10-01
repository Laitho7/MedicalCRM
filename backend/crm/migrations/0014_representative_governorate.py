from django.db import migrations, models


GOVERNORATE_BY_NAME = {
    "Damascus": [
        ("Alaa", "Alashkar"),
        ("Alaa", "Soliman"),
        ("Ghaidaa", "Alkhutaba"),
        ("Lynn", "Ghanem"),
        ("Majd", "Raslan"),
        ("Rama", "Kabbani"),
        ("Rand", "Alassaf"),
    ],
    "Aleppo": [("Mustafa", "Mahmod"), ("Hadeel", "Kanaa"), ("Leslie", "Shennekji")],
    "Latakia": [("Hanen", "Alkaseer"), ("Mohammed", "Mresh")],
    "Tartus": [("Nagham", "Mohammad")],
    "Homs": [("Ali", "Saqer"), ("Sleman", "Almehrez"), ("Maram", "Groog")],
}


def backfill_representative_governorates(apps, schema_editor):
    Representative = apps.get_model("crm", "Representative")
    for governorate, names in GOVERNORATE_BY_NAME.items():
        for first_name, last_name in names:
            matches = Representative.objects.filter(
                is_active=True,
                user__first_name=first_name,
                user__last_name=last_name,
            )
            if matches.count() == 1:
                matches.update(governorate=governorate)


def clear_representative_governorates(apps, schema_editor):
    Representative = apps.get_model("crm", "Representative")
    for names in GOVERNORATE_BY_NAME.values():
        for first_name, last_name in names:
            Representative.objects.filter(
                is_active=True,
                user__first_name=first_name,
                user__last_name=last_name,
            ).update(governorate=None)


class Migration(migrations.Migration):
    dependencies = [("crm", "0013_area_governorate_visitreportuserstate")]

    operations = [
        migrations.AddField(
            model_name="representative",
            name="governorate",
            field=models.CharField(
                blank=True,
                choices=[
                    ("Damascus", "Damascus"),
                    ("Aleppo", "Aleppo"),
                    ("Latakia", "Latakia"),
                    ("Tartus", "Tartus"),
                    ("Homs", "Homs"),
                ],
                max_length=20,
                null=True,
            ),
        ),
        migrations.RunPython(
            backfill_representative_governorates,
            clear_representative_governorates,
        ),
    ]
