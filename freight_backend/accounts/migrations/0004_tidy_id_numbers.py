from django.db import migrations


def tidy(apps, schema_editor):
    from accounts.id_numbers import tidy_id_number
    User = apps.get_model("accounts", "User")
    for pk, number in User.objects.exclude(national_id_number="").values_list("pk", "national_id_number"):
        tidied = tidy_id_number(number)
        if tidied != number:
            User.objects.filter(pk=pk).update(national_id_number=tidied)


class Migration(migrations.Migration):
    dependencies = [("accounts", "0003_user_is_email_verified_user_otp_code_and_more")]
    operations = [migrations.RunPython(tidy, migrations.RunPython.noop)]
