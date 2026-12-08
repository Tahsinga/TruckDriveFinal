from django.db import migrations, models


def rename_admin_rooms(apps, schema_editor):
    apps.get_model("messaging", "ChatRoom").objects.filter(type="ADMIN").update(
        name="TruckRequest Support"
    )


class Migration(migrations.Migration):
    dependencies = [("messaging", "0004_chatmessage_is_important")]

    operations = [
        # Announcements are posted into the Support chat and can be long.
        migrations.AlterField(
            model_name="chatmessage",
            name="message",
            field=models.CharField(max_length=1200),
        ),
        migrations.RunPython(rename_admin_rooms, migrations.RunPython.noop),
    ]
