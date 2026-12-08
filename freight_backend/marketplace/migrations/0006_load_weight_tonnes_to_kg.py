from django.db import migrations, models


def tonnes_to_kg(apps, schema_editor):
    Load = apps.get_model('marketplace', 'Load')
    for load in Load.objects.all():
        if load.weight_kg is not None:
            load.weight_kg = load.weight_kg * 1000
            load.save(update_fields=['weight_kg'])


def kg_to_tonnes(apps, schema_editor):
    Load = apps.get_model('marketplace', 'Load')
    for load in Load.objects.all():
        if load.weight_kg is not None:
            load.weight_kg = load.weight_kg / 1000
            load.save(update_fields=['weight_kg'])


class Migration(migrations.Migration):

    dependencies = [
        ('marketplace', '0005_systemconfiguration'),
    ]

    operations = [
        # Widen first, while the column still holds tonnes-scale values, so
        # the post-rename x1000 conversion below has room (was max 9999.99).
        migrations.AlterField(
            model_name='load',
            name='weight_tonnes',
            field=models.DecimalField(max_digits=9, decimal_places=2),
        ),
        migrations.RenameField(
            model_name='load',
            old_name='weight_tonnes',
            new_name='weight_kg',
        ),
        migrations.RunPython(tonnes_to_kg, reverse_code=kg_to_tonnes),
    ]
