from django.contrib.auth.models import AbstractUser
from django.db import models
import random
from django.utils import timezone
from datetime import timedelta

class User(AbstractUser):
    """Custom user supporting the two-sided marketplace.

    A single account model carries a `role` so the same auth + profile
    machinery serves shippers, drivers and fleet owners.
    """

    class Role(models.TextChoices):
        SHIPPER = "shipper", "Shipper"
        DRIVER = "driver", "Driver"
        FLEET_OWNER = "fleet_owner", "Fleet owner"
        ADMIN = "admin", "Admin"

    role = models.CharField(
        max_length=20, choices=Role.choices, default=Role.SHIPPER
    )
    phone = models.CharField(max_length=20, blank=True)
    company_name = models.CharField(max_length=120, blank=True)
    is_verified = models.BooleanField(default=False)
    verified_at = models.DateTimeField(null=True, blank=True)

    # Driver verification documents
    national_id_number = models.CharField(max_length=50, blank=True)
    national_id_image = models.ImageField(upload_to="verification/ids/", null=True, blank=True)
    license_number = models.CharField(max_length=50, blank=True)
    license_image = models.ImageField(upload_to="verification/licenses/", null=True, blank=True)
    license_expiry = models.DateField(null=True, blank=True)

    rating_avg = models.DecimalField(
        max_digits=3, decimal_places=2, default=0
    )
    rating_count = models.PositiveIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)
    # models.py

    # ... your existing fields ...
    is_email_verified = models.BooleanField(default=False)
    otp_code = models.CharField(max_length=6, blank=True, null=True)
    otp_created_at = models.DateTimeField(blank=True, null=True)

    def generate_otp(self):
        self.otp_code = str(random.randint(100000, 999999))
        self.otp_created_at = timezone.now()
        self.save(update_fields=["otp_code", "otp_created_at"])
        return self.otp_code

    def is_otp_valid(self, code, expiry_minutes=10):
        if not self.otp_code or not self.otp_created_at:
            return False
        if self.otp_code != code:
            return False
        if timezone.now() > self.otp_created_at + timedelta(minutes=expiry_minutes):
            return False
        return True
    @property
    def is_driver(self):
        return self.role in (self.Role.DRIVER, self.Role.FLEET_OWNER)

    @property
    def is_shipper(self):
        return self.role == self.Role.SHIPPER

    @property
    def is_admin(self):
        return self.role == self.Role.ADMIN

    def __str__(self):
        return f"{self.username} ({self.role})"

    def save(self, *args, **kwargs):
        from .id_numbers import tidy_id_number
        self.national_id_number = tidy_id_number(self.national_id_number)
        # Every admin check in the API looks at `role == "admin"`, so a
        # superuser made with `manage.py createsuperuser` (which would
        # otherwise default to "shipper") must carry the admin role too.
        if self.is_superuser:
            self.role = self.Role.ADMIN
        if self.pk is None and self.is_verified and self.verified_at is None:
            # Created already-verified (e.g. by an admin from the web console).
            self.verified_at = timezone.now()
        if self.pk:
            old_user = User.objects.get(pk=self.pk)
            if not old_user.is_verified and self.is_verified:
                self.verified_at = timezone.now()
        super().save(*args, **kwargs)
