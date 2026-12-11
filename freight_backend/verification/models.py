"""Who is behind each account: personal details, next of kin, identity
documents, a face scan from several angles and, for drivers, photos of each
truck's condition. An admin reviews it all and approves or rejects.

Photos are stored under random names and never get a public address: they
are only sent through views that check the person asking (see views.py).
"""
import os
import uuid

from django.conf import settings
from django.core.files.storage import FileSystemStorage
from django.db import models


class PrivateStorage(FileSystemStorage):
    """A folder the web server doesn't serve. The path is read from settings
    each time, so tests (override_settings) and env changes are respected."""

    @property
    def base_location(self):
        return settings.PRIVATE_MEDIA_ROOT

    @property
    def location(self):
        return os.path.abspath(self.base_location)

    @property
    def base_url(self):
        return None


def private_storage():
    return PrivateStorage()


def _private_upload(instance, filename):
    ext = os.path.splitext(filename)[1].lower()
    if ext not in (".jpg", ".jpeg", ".png", ".webp", ".heic", ".pdf"):
        ext = ".jpg"
    return f"{uuid.uuid4().hex[:2]}/{uuid.uuid4().hex}{ext}"


class Verification(models.Model):
    class Status(models.TextChoices):
        NOT_SUBMITTED = "not_submitted", "Not submitted"
        PENDING = "pending", "Waiting for review"
        APPROVED = "approved", "Approved"
        REJECTED = "rejected", "Needs changes"

    user = models.OneToOneField(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE,
        related_name="verification",
    )
    status = models.CharField(
        max_length=20, choices=Status.choices, default=Status.NOT_SUBMITTED
    )

    # Personal (name, phone, ID number, licence number and expiry live on User)
    date_of_birth = models.DateField(null=True, blank=True)
    gender = models.CharField(max_length=20, blank=True)
    home_address = models.CharField(max_length=255, blank=True)
    city = models.CharField(max_length=80, blank=True)
    country = models.CharField(max_length=80, blank=True)

    # Driver
    license_class = models.CharField(max_length=20, blank=True)
    years_driving = models.PositiveSmallIntegerField(null=True, blank=True)

    # Next of kin
    next_of_kin_name = models.CharField(max_length=120, blank=True)
    next_of_kin_relationship = models.CharField(max_length=60, blank=True)
    next_of_kin_phone = models.CharField(max_length=30, blank=True)
    next_of_kin_address = models.CharField(max_length=255, blank=True)

    # Shipper's business (optional)
    company_reg_number = models.CharField(max_length=60, blank=True)
    company_address = models.CharField(max_length=255, blank=True)

    # Review
    submitted_at = models.DateTimeField(null=True, blank=True)
    reviewed_at = models.DateTimeField(null=True, blank=True)
    reviewed_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, null=True, blank=True,
        on_delete=models.SET_NULL, related_name="verifications_reviewed",
    )
    rejection_reason = models.TextField(blank=True)
    admin_notes = models.TextField(blank=True)
    # Last AI first look at the photos (see ai_check.py)
    ai_check = models.JSONField(null=True, blank=True)
    ai_checked_at = models.DateTimeField(null=True, blank=True)
    # When the automatic check (shippers) started for the last submission
    ai_started_at = models.DateTimeField(null=True, blank=True)

    updated_at = models.DateTimeField(auto_now=True)

    def __str__(self):
        return f"{self.user} - {self.status}"


class IdentityPhoto(models.Model):
    class Kind(models.TextChoices):
        FACE_FRONT = "face_front", "Face: looking straight"
        FACE_LEFT = "face_left", "Face: turned left"
        FACE_RIGHT = "face_right", "Face: turned right"
        FACE_UP = "face_up", "Face: chin up"
        FACE_DOWN = "face_down", "Face: chin down"
        ID_FRONT = "id_front", "National ID: front"
        ID_BACK = "id_back", "National ID: back"
        LICENSE_FRONT = "license_front", "Driver's licence: front"
        LICENSE_BACK = "license_back", "Driver's licence: back"
        PROOF_OF_ADDRESS = "proof_of_address", "Proof of address"
        POLICE_CLEARANCE = "police_clearance", "Police clearance"
        COMPANY_CERTIFICATE = "company_certificate", "Company registration"

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE,
        related_name="identity_photos",
    )
    kind = models.CharField(max_length=30, choices=Kind.choices)
    image = models.FileField(upload_to=_private_upload, storage=private_storage)
    uploaded_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["user", "kind"], name="one_identity_photo_per_kind"),
        ]


class VehiclePhoto(models.Model):
    class Kind(models.TextChoices):
        FRONT = "front", "Front"
        BACK = "back", "Back"
        LEFT = "left", "Left side"
        RIGHT = "right", "Right side"
        CAB = "cab", "Inside the cab"
        PLATE = "plate", "Number plate"
        TYRES = "tyres", "Tyres"
        REGISTRATION = "registration", "Registration book"
        INSURANCE = "insurance", "Insurance"

    vehicle = models.ForeignKey(
        "marketplace.Vehicle", on_delete=models.CASCADE, related_name="photos",
    )
    kind = models.CharField(max_length=20, choices=Kind.choices)
    image = models.FileField(upload_to=_private_upload, storage=private_storage)
    uploaded_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["vehicle", "kind"], name="one_vehicle_photo_per_kind"),
        ]
