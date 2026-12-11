from django.contrib.auth import get_user_model
from django.urls import reverse
from rest_framework import serializers

from .models import IdentityPhoto, Verification, VehiclePhoto
from . import ai_check, rules

User = get_user_model()

# Details the user fills in. Some live on User, the rest on Verification.
USER_FIELDS = ("first_name", "last_name", "phone", "company_name",
               "national_id_number", "license_number", "license_expiry")
VERIFICATION_FIELDS = (
    "date_of_birth", "gender", "home_address", "city", "country",
    "license_class", "years_driving",
    "next_of_kin_name", "next_of_kin_relationship", "next_of_kin_phone",
    "next_of_kin_address", "company_reg_number", "company_address",
)


class DetailsSerializer(serializers.Serializer):
    first_name = serializers.CharField(max_length=150, required=False, allow_blank=True)
    last_name = serializers.CharField(max_length=150, required=False, allow_blank=True)
    phone = serializers.CharField(max_length=30, required=False, allow_blank=True)
    company_name = serializers.CharField(max_length=120, required=False, allow_blank=True)
    national_id_number = serializers.CharField(max_length=40, required=False, allow_blank=True)
    license_number = serializers.CharField(max_length=40, required=False, allow_blank=True)
    license_expiry = serializers.DateField(required=False, allow_null=True)
    date_of_birth = serializers.DateField(required=False, allow_null=True)
    gender = serializers.CharField(max_length=20, required=False, allow_blank=True)
    home_address = serializers.CharField(max_length=255, required=False, allow_blank=True)
    city = serializers.CharField(max_length=80, required=False, allow_blank=True)
    country = serializers.CharField(max_length=80, required=False, allow_blank=True)
    license_class = serializers.CharField(max_length=20, required=False, allow_blank=True)
    years_driving = serializers.IntegerField(min_value=0, max_value=80, required=False, allow_null=True)
    next_of_kin_name = serializers.CharField(max_length=120, required=False, allow_blank=True)
    next_of_kin_relationship = serializers.CharField(max_length=60, required=False, allow_blank=True)
    next_of_kin_phone = serializers.CharField(max_length=30, required=False, allow_blank=True)
    next_of_kin_address = serializers.CharField(max_length=255, required=False, allow_blank=True)
    company_reg_number = serializers.CharField(max_length=60, required=False, allow_blank=True)
    company_address = serializers.CharField(max_length=255, required=False, allow_blank=True)

    def _user_field_max(self, name):
        try:
            return User._meta.get_field(name).max_length
        except Exception:
            return None

    def validate(self, attrs):
        # Keep within the real column sizes on User.
        for name in ("first_name", "last_name", "phone", "company_name",
                     "national_id_number", "license_number"):
            limit = self._user_field_max(name)
            if name in attrs and limit and len(attrs[name] or "") > limit:
                raise serializers.ValidationError({name: f"At most {limit} characters."})
        return attrs


def _photo(photo, kind_of):
    if photo is None:
        return None
    return {
        "id": photo.id,
        "uploaded_at": photo.uploaded_at,
        "url": reverse(f"verification-file-{kind_of}", args=[photo.id]),
    }


def _kinds(kinds, required, choices):
    return [{"kind": k, "label": choices(k).label, "required": required} for k in kinds]


def build_record(user, verification, include_admin=False):
    """Everything about one account's verification, for the app or the console."""
    fields, photos, optional, needs_vehicle = rules.requirements(user)
    have = {p.kind: p for p in user.identity_photos.all()}
    details = {name: getattr(user, name) for name in USER_FIELDS}
    details.update({name: getattr(verification, name) for name in VERIFICATION_FIELDS})

    vehicles = []
    if needs_vehicle:
        for veh in user.vehicles.all().prefetch_related("photos"):
            got = {p.kind: p for p in veh.photos.all()}
            vehicles.append({
                "id": veh.id,
                "plate_number": veh.plate_number,
                "truck_type": veh.truck_type,
                "make_model": veh.make_model,
                "year": veh.year,
                "capacity_tonnes": str(veh.capacity_tonnes),
                "photos": {k: _photo(p, "vehicle") for k, p in got.items()},
            })

    photo_kinds = _kinds(photos, True, IdentityPhoto.Kind) + _kinds(optional, False, IdentityPhoto.Kind)
    if user.company_name and not user.is_driver:
        for item in photo_kinds:
            if item["kind"] == IdentityPhoto.Kind.COMPANY_CERTIFICATE:
                item["required"] = True

    missing = rules.missing(user, verification)
    record = {
        "user_id": user.id,
        "username": user.username,
        "email": user.email,
        "role": user.role,
        "is_verified": user.is_verified,
        "status": verification.status,
        "status_label": verification.get_status_display(),
        "rejection_reason": verification.rejection_reason,
        "submitted_at": verification.submitted_at,
        "reviewed_at": verification.reviewed_at,
        "details": details,
        "required_fields": [{"field": f, "label": label} for f, label, _ in fields],
        "photo_kinds": photo_kinds,
        "photos": {k: _photo(p, "identity") for k, p in have.items()},
        "needs_vehicle": needs_vehicle,
        "vehicle_photo_kinds": (
            _kinds(rules.VEHICLE_PHOTOS, True, VehiclePhoto.Kind)
            + _kinds(rules.VEHICLE_OPTIONAL, False, VehiclePhoto.Kind)
        ) if needs_vehicle else [],
        "vehicles": vehicles,
        "missing": missing,
        "ai_feedback": ai_check.feedback(user, verification),
        "can_submit": not missing and verification.status in (
            Verification.Status.NOT_SUBMITTED, Verification.Status.REJECTED),
    }
    if include_admin:
        record.update({
            "full_name": user.get_full_name(),
            "date_joined": getattr(user, "created_at", None) or user.date_joined,
            "admin_notes": verification.admin_notes,
            "reviewed_by": verification.reviewed_by.username if verification.reviewed_by else None,
            "is_active": user.is_active,
            "ai_available": ai_check.available(),
            "ai_check": ai_check.saved(user, verification),
        })
    return record
