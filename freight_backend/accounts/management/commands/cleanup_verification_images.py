from datetime import timedelta
from django.core.management.base import BaseCommand
from django.utils import timezone
from django.contrib.auth import get_user_model

User = get_user_model()

class Command(BaseCommand):
    help = 'Deletes driver verification images 48 hours after confirmation'

    def handle(self, *args, **options):
        # Find verified users whose confirmation was more than 48 hours ago
        threshold = timezone.now() - timedelta(hours=48)
        users = User.objects.filter(
            is_verified=True,
            verified_at__lte=threshold
        ).exclude(national_id_image='', license_image='')

        count = 0
        for user in users:
            deleted = False
            if user.national_id_image:
                user.national_id_image.delete(save=False)
                user.national_id_image = ''
                deleted = True
            if user.license_image:
                user.license_image.delete(save=False)
                user.license_image = ''
                deleted = True

            if deleted:
                user.save()
                count += 1

        self.stdout.write(self.style.SUCCESS(f'Successfully cleaned up images for {count} users'))
