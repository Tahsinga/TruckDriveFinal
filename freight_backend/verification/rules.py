"""What each kind of account must provide before it can be submitted."""
from .models import IdentityPhoto as P, VehiclePhoto as V

FACE = [P.Kind.FACE_FRONT, P.Kind.FACE_LEFT, P.Kind.FACE_RIGHT,
        P.Kind.FACE_UP, P.Kind.FACE_DOWN]

DRIVER_PHOTOS = FACE + [P.Kind.ID_FRONT, P.Kind.ID_BACK,
                        P.Kind.LICENSE_FRONT, P.Kind.LICENSE_BACK]
DRIVER_OPTIONAL = [P.Kind.PROOF_OF_ADDRESS, P.Kind.POLICE_CLEARANCE]

SHIPPER_PHOTOS = FACE + [P.Kind.ID_FRONT, P.Kind.ID_BACK]
SHIPPER_OPTIONAL = [P.Kind.PROOF_OF_ADDRESS, P.Kind.COMPANY_CERTIFICATE]

VEHICLE_PHOTOS = [V.Kind.FRONT, V.Kind.BACK, V.Kind.LEFT, V.Kind.RIGHT,
                  V.Kind.CAB, V.Kind.PLATE, V.Kind.REGISTRATION]
VEHICLE_OPTIONAL = [V.Kind.TYRES, V.Kind.INSURANCE]

# (field, label, where): where is "user" (User model) or "v" (Verification)
_PERSONAL = [
    ("first_name", "First name", "user"),
    ("last_name", "Surname", "user"),
    ("phone", "Phone number", "user"),
    ("date_of_birth", "Date of birth", "v"),
    ("national_id_number", "National ID number", "user"),
    ("home_address", "Home address", "v"),
    ("city", "City or town", "v"),
    ("country", "Country", "v"),
]
_KIN = [
    ("next_of_kin_name", "Next of kin: name", "v"),
    ("next_of_kin_relationship", "Next of kin: relationship", "v"),
    ("next_of_kin_phone", "Next of kin: phone", "v"),
]
DRIVER_FIELDS = _PERSONAL + [
    ("license_number", "Licence number", "user"),
    ("license_class", "Licence class", "v"),
    ("license_expiry", "Licence expiry date", "user"),
] + _KIN
SHIPPER_FIELDS = _PERSONAL + _KIN


def requirements(user):
    if user.is_driver:
        return DRIVER_FIELDS, DRIVER_PHOTOS, DRIVER_OPTIONAL, True
    return SHIPPER_FIELDS, SHIPPER_PHOTOS, SHIPPER_OPTIONAL, False


def missing(user, verification):
    """Human-readable list of what's still needed before submitting."""
    fields, photos, _, needs_vehicle = requirements(user)
    out = []
    for name, label, where in fields:
        obj = user if where == "user" else verification
        if not getattr(obj, name, None):
            out.append(label)
    have = set(user.identity_photos.values_list("kind", flat=True))
    for kind in photos:
        if kind not in have:
            out.append(P.Kind(kind).label)
    if user.company_name and not user.is_driver:
        if P.Kind.COMPANY_CERTIFICATE not in have:
            out.append(P.Kind.COMPANY_CERTIFICATE.label)
        if not verification.company_reg_number:
            out.append("Company registration number")
    if needs_vehicle:
        vehicles = list(user.vehicles.all()) if hasattr(user, "vehicles") else []
        if not vehicles:
            out.append("At least one truck")
        for veh in vehicles:
            got = set(veh.photos.values_list("kind", flat=True))
            for kind in VEHICLE_PHOTOS:
                if kind not in got:
                    out.append(f"{veh.plate_number}: {V.Kind(kind).label}")
    return out
