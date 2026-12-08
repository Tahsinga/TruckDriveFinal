from django.db import migrations, models

from marketplace.models import generate_tracking_code


def backfill_tracking_codes(apps, schema_editor):
    Trip = apps.get_model('marketplace', 'Trip')
    existing = set(Trip.objects.exclude(tracking_code='').values_list('tracking_code', flat=True))
    for trip in Trip.objects.filter(tracking_code=''):
        code = generate_tracking_code()
        while code in existing:
            code = generate_tracking_code()
        existing.add(code)
        trip.tracking_code = code
        trip.save(update_fields=['tracking_code'])


def noop_reverse(apps, schema_editor):
    pass


class Migration(migrations.Migration):

    dependencies = [
        ('marketplace', '0007_loadstop_loadstop_unique_load_stop_sequence'),
    ]

    operations = [
        # Step 1: add the column without the unique constraint yet -- every
        # existing row starts blank, and multiple blank values would violate
        # uniqueness before the backfill below gives each one a real code.
        migrations.AddField(
            model_name='trip',
            name='tracking_code',
            field=models.CharField(max_length=12, blank=True, default=''),
        ),
        migrations.RunPython(backfill_tracking_codes, reverse_code=noop_reverse),
        # Step 2: now that every row has a distinct code, enforce it going
        # forward -- matches the model's final field definition.
        migrations.AlterField(
            model_name='trip',
            name='tracking_code',
            field=models.CharField(max_length=12, unique=True, db_index=True, blank=True),
        ),
    ]
