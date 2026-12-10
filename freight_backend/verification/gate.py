"""The one check the rest of the API uses: is this account verified?"""
from django.conf import settings
from rest_framework.exceptions import PermissionDenied


class VerificationRequired(PermissionDenied):
    default_code = "verification_required"


def is_cleared(user):
    if not getattr(settings, "REQUIRE_VERIFICATION", True):
        return True
    return bool(user.is_admin or user.is_verified)


def require_verified(user, action):
    """Raise a friendly 403 the app recognises by its `code`."""
    if is_cleared(user):
        return
    raise VerificationRequired({
        "detail": f"Verify your account before you can {action}. "
                  "Open Verify my account and send your details for review.",
        "code": "verification_required",
    })
