import mimetypes

from django.contrib.auth import get_user_model
from django.db import transaction
from django.db.models import Case, IntegerField, Q, Value, When
from django.http import FileResponse, Http404
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import status
from rest_framework.parsers import FormParser, JSONParser, MultiPartParser
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from config import emails
from marketplace.models import Vehicle
from marketplace.permissions import IsAdmin
from notifications.models import Notification
from notifications.utils import send_user_notification

from . import ai_check
from .models import IdentityPhoto, Verification, VehiclePhoto
from .serializers import (
    USER_FIELDS, VERIFICATION_FIELDS, DetailsSerializer, build_record,
)

User = get_user_model()

MAX_UPLOAD = 12 * 1024 * 1024
IMAGE_TYPES = {"JPEG", "PNG", "WEBP", "MPO", "HEIF", "HEIC"}
# Documents may also be a PDF; faces and trucks must be photos.
DOCUMENT_KINDS = {
    IdentityPhoto.Kind.PROOF_OF_ADDRESS, IdentityPhoto.Kind.POLICE_CLEARANCE,
    IdentityPhoto.Kind.COMPANY_CERTIFICATE,
}


def _record_for(user):
    verification, _ = Verification.objects.get_or_create(user=user)
    if verification.status == Verification.Status.APPROVED and not user.is_verified:
        # An admin switched the account back to unverified: let the person
        # send their details again instead of leaving them stuck.
        verification.status = Verification.Status.REJECTED
        verification.rejection_reason = (
            "Your approval was removed. Check your details and send them again."
        )
        verification.save()
    return verification


def _check_upload(upload, allow_pdf):
    if upload is None:
        return "Choose a photo to upload."
    if upload.size > MAX_UPLOAD:
        return "That file is too big. Use a photo under 12 MB."
    head = upload.read(5)
    upload.seek(0)
    if allow_pdf and head == b"%PDF-":
        return None
    try:
        from PIL import Image
        with Image.open(upload) as img:
            img.verify()
            kind = img.format
    except Exception:
        return "That doesn't look like a photo. Take the picture again."
    finally:
        upload.seek(0)
    if kind not in IMAGE_TYPES:
        return "Use a JPG or PNG photo."
    return None


def _replace(model, lookup, upload):
    """One photo per kind: a new upload replaces the old one and its file."""
    old = model.objects.filter(**lookup).first()
    if old:
        old.image.delete(save=False)
        old.image = upload
        old.save()
        return old
    return model.objects.create(image=upload, **lookup)


def _editable(verification):
    return verification.status not in (Verification.Status.PENDING, Verification.Status.APPROVED)


LOCKED = {
    Verification.Status.PENDING: "Your details are being reviewed. You can't change them until the review is done.",
    Verification.Status.APPROVED: "Your account is already verified. Contact support to change your details.",
}


class MyVerificationView(APIView):
    """GET what's done and what's missing; PATCH personal and next-of-kin details."""
    permission_classes = [IsAuthenticated]

    def get(self, request):
        return Response(build_record(request.user, _record_for(request.user)))

    def patch(self, request):
        user = request.user
        verification = _record_for(user)
        if not _editable(verification):
            return Response({"detail": LOCKED[verification.status]}, status=status.HTTP_409_CONFLICT)
        ser = DetailsSerializer(data=request.data, partial=True)
        ser.is_valid(raise_exception=True)
        data = ser.validated_data
        user_changes = [f for f in USER_FIELDS if f in data]
        ver_changes = [f for f in VERIFICATION_FIELDS if f in data]
        for f in user_changes:
            setattr(user, f, data[f] if data[f] is not None else (None if f == "license_expiry" else ""))
        for f in ver_changes:
            value = data[f]
            if value is None and f not in ("date_of_birth", "years_driving"):
                value = ""
            setattr(verification, f, value)
        with transaction.atomic():
            if user_changes:
                user.save(update_fields=user_changes)
            if ver_changes:
                verification.save()
        return Response(build_record(user, verification))


class MyIdentityPhotoView(APIView):
    """POST kind + image: a face angle, ID side, licence side or document."""
    permission_classes = [IsAuthenticated]
    parser_classes = [MultiPartParser, FormParser]

    def post(self, request):
        user = request.user
        verification = _record_for(user)
        if not _editable(verification):
            return Response({"detail": LOCKED[verification.status]}, status=status.HTTP_409_CONFLICT)
        kind = request.data.get("kind")
        if kind not in IdentityPhoto.Kind.values:
            return Response({"detail": "Unknown photo type."}, status=status.HTTP_400_BAD_REQUEST)
        upload = request.FILES.get("image")
        problem = _check_upload(upload, allow_pdf=kind in DOCUMENT_KINDS)
        if problem:
            return Response({"detail": problem}, status=status.HTTP_400_BAD_REQUEST)
        _replace(IdentityPhoto, {"user": user, "kind": kind}, upload)
        return Response(build_record(user, verification), status=status.HTTP_201_CREATED)


class MyVehiclePhotoView(APIView):
    """POST kind + image for one of the driver's own trucks. Allowed any time,
    so a verified driver can add a new truck; the admin sees it on the record."""
    permission_classes = [IsAuthenticated]
    parser_classes = [MultiPartParser, FormParser]

    def post(self, request, vehicle_id):
        user = request.user
        vehicle = get_object_or_404(Vehicle, pk=vehicle_id, owner=user)
        kind = request.data.get("kind")
        if kind not in VehiclePhoto.Kind.values:
            return Response({"detail": "Unknown photo type."}, status=status.HTTP_400_BAD_REQUEST)
        upload = request.FILES.get("image")
        allow_pdf = kind in (VehiclePhoto.Kind.REGISTRATION, VehiclePhoto.Kind.INSURANCE)
        problem = _check_upload(upload, allow_pdf=allow_pdf)
        if problem:
            return Response({"detail": problem}, status=status.HTTP_400_BAD_REQUEST)
        _replace(VehiclePhoto, {"vehicle": vehicle, "kind": kind}, upload)
        return Response(build_record(user, _record_for(user)), status=status.HTTP_201_CREATED)


class SubmitVerificationView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        user = request.user
        verification = _record_for(user)
        if not _editable(verification):
            return Response({"detail": LOCKED[verification.status]}, status=status.HTTP_409_CONFLICT)
        record = build_record(user, verification)
        if record["missing"]:
            return Response(
                {"detail": "Some things are still missing.", "missing": record["missing"]},
                status=status.HTTP_400_BAD_REQUEST,
            )
        verification.status = Verification.Status.PENDING
        verification.submitted_at = timezone.now()
        verification.rejection_reason = ""
        check_now = ai_check.auto_applies(user)
        verification.ai_started_at = timezone.now() if check_now else None
        verification.save()
        emails.send_verification_received(user)
        if check_now:
            transaction.on_commit(lambda: ai_check.start_auto(user.pk))
        return Response(build_record(user, verification))


class FixVerificationView(APIView):
    """POST: the first check found something, so let the shipper take their
    details back, fix them and send again instead of waiting for the admin."""
    permission_classes = [IsAuthenticated]

    def post(self, request):
        user = request.user
        verification = _record_for(user)
        said = ai_check.feedback(user, verification)
        if not said or said["state"] != "issues":
            return Response({"detail": "There is nothing to fix right now."},
                            status=status.HTTP_409_CONFLICT)
        # Only if still waiting: an admin may have just approved it.
        Verification.objects.filter(pk=verification.pk, status=Verification.Status.PENDING).update(
            status=Verification.Status.REJECTED, rejection_reason="\n".join(said["items"]))
        verification.refresh_from_db()
        return Response(build_record(user, verification))


def _send_file(field):
    try:
        handle = field.open("rb")
    except (FileNotFoundError, ValueError):
        raise Http404
    content_type = mimetypes.guess_type(field.name)[0] or "application/octet-stream"
    response = FileResponse(handle, content_type=content_type)
    response["Cache-Control"] = "private, no-store"
    response["X-Content-Type-Options"] = "nosniff"
    response["Content-Disposition"] = "inline"
    return response


class IdentityFileView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request, pk):
        photo = get_object_or_404(IdentityPhoto, pk=pk)
        if photo.user_id != request.user.id and not request.user.is_admin:
            raise Http404
        return _send_file(photo.image)


class VehicleFileView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request, pk):
        photo = get_object_or_404(VehiclePhoto.objects.select_related("vehicle"), pk=pk)
        if photo.vehicle.owner_id != request.user.id and not request.user.is_admin:
            raise Http404
        return _send_file(photo.image)


# --- Admin review ------------------------------------------------------------

class AdminVerificationListView(APIView):
    """GET ?status=pending|approved|rejected|not_submitted|all &role= &search="""
    permission_classes = [IsAdmin]

    def get(self, request):
        users = User.objects.exclude(role=User.Role.ADMIN).select_related("verification")
        wanted = request.query_params.get("status", "pending")
        if wanted == "not_submitted":
            users = users.filter(Q(verification__isnull=True) | Q(verification__status=wanted))
        elif wanted != "all":
            users = users.filter(verification__status=wanted)
        role = request.query_params.get("role")
        if role:
            users = users.filter(role=role)
        search = (request.query_params.get("search") or "").strip()
        if search:
            users = users.filter(
                Q(username__icontains=search) | Q(first_name__icontains=search)
                | Q(last_name__icontains=search) | Q(phone__icontains=search)
                | Q(email__icontains=search) | Q(national_id_number__icontains=search)
            )
        users = users.annotate(
            _order=Case(
                When(verification__status=Verification.Status.PENDING, then=Value(0)),
                default=Value(1), output_field=IntegerField(),
            )
        ).order_by("_order", "verification__submitted_at", "-id")[:300]

        rows = []
        for user in users:
            v = getattr(user, "verification", None)
            face = None
            if v is not None:
                face = user.identity_photos.filter(kind=IdentityPhoto.Kind.FACE_FRONT).first()
            rows.append({
                "user_id": user.id,
                "username": user.username,
                "full_name": user.get_full_name(),
                "role": user.role,
                "phone": user.phone,
                "is_verified": user.is_verified,
                "status": v.status if v else Verification.Status.NOT_SUBMITTED,
                "submitted_at": v.submitted_at if v else None,
                "reviewed_at": v.reviewed_at if v else None,
                # Only while it still matches what was last sent.
                "ai": (v.ai_check or {}).get("overall") if v and v.ai_checked_at and (
                    not v.submitted_at or v.ai_checked_at >= v.submitted_at) else None,
                "face_url": f"/api/verification/files/identity/{face.id}/" if face else None,
            })
        counts = {
            s: Verification.objects.filter(status=s).exclude(user__role=User.Role.ADMIN).count()
            for s in (Verification.Status.PENDING, Verification.Status.APPROVED, Verification.Status.REJECTED)
        }
        return Response({"results": rows, "counts": counts})


class AdminVerificationDetailView(APIView):
    permission_classes = [IsAdmin]

    def get(self, request, user_id):
        user = get_object_or_404(User, pk=user_id)
        verification = _record_for(user)
        if ai_check.approve_if_clear(user):  # a pass someone is still waiting on
            user.refresh_from_db()
            verification.refresh_from_db()
        return Response(build_record(user, verification, include_admin=True))

    def patch(self, request, user_id):
        """The admin's private notes and/or corrections to any detail the person
        gave (date of birth, address, next of kin...), at any stage."""
        user = get_object_or_404(User, pk=user_id)
        verification = _record_for(user)
        if "admin_notes" in request.data:
            verification.admin_notes = str(request.data.get("admin_notes") or "")[:5000]
        ser = DetailsSerializer(data=request.data, partial=True)
        ser.is_valid(raise_exception=True)
        data = ser.validated_data
        user_changes = [f for f in USER_FIELDS if f in data]
        for f in user_changes:
            setattr(user, f, data[f] if data[f] is not None else (None if f == "license_expiry" else ""))
        for f in VERIFICATION_FIELDS:
            if f in data:
                value = data[f]
                if value is None and f not in ("date_of_birth", "years_driving"):
                    value = ""
                setattr(verification, f, value)
        with transaction.atomic():
            if user_changes:
                user.save(update_fields=user_changes)
            verification.save()
        details_changed = bool(user_changes) or any(f in data for f in VERIFICATION_FIELDS)
        # A correction that makes everything match approves them at once, even
        # if they had been turned down over that detail. Notes alone never do.
        if details_changed and ai_check.approve_if_clear(user, also_rejected=True):
            user.refresh_from_db()
            verification.refresh_from_db()
        return Response(build_record(user, verification, include_admin=True))


class AdminAiCheckView(APIView):
    """POST: have Gemini look at the photos now. It only advises the admin."""
    permission_classes = [IsAdmin]

    def post(self, request, user_id):
        user = get_object_or_404(User, pk=user_id)
        verification = _record_for(user)
        try:
            ai_check.run(user, verification, also_rejected=True)
        except ai_check.AiCheckError as exc:
            return Response({"detail": str(exc)}, status=status.HTTP_503_SERVICE_UNAVAILABLE)
        user.refresh_from_db()  # a clear pass may have approved them
        verification.refresh_from_db()
        return Response(build_record(user, verification, include_admin=True))


def approve(user, verification, by):
    """Approve an account. by=None means the AI check approved it."""
    with transaction.atomic():
        verification.status = Verification.Status.APPROVED
        verification.reviewed_at = timezone.now()
        verification.reviewed_by = by
        verification.rejection_reason = ""
        if by is None:
            note = f"Approved automatically on {timezone.localtime():%d %b %Y %H:%M}: the AI check found no problems."
            verification.admin_notes = (verification.admin_notes + "\n" + note).strip()
        verification.save()
        if not user.is_verified:
            user.is_verified = True
            user.save()
    send_user_notification(
        user,
        title="You're verified",
        message="Your account has been approved. You can now use everything on innTruck.",
        notification_type=Notification.NotificationType.SYSTEM,
        data={"type": "verification", "status": "approved"},
    )
    emails.send_verification_approved(user)


class AdminApproveView(APIView):
    permission_classes = [IsAdmin]

    def post(self, request, user_id):
        user = get_object_or_404(User, pk=user_id)
        verification = _record_for(user)
        approve(user, verification, by=request.user)
        return Response(build_record(user, verification, include_admin=True))


class AdminRejectView(APIView):
    permission_classes = [IsAdmin]

    def post(self, request, user_id):
        user = get_object_or_404(User, pk=user_id)
        reason = str(request.data.get("reason", "")).strip()
        if not reason:
            return Response(
                {"detail": "Tell the user what to fix."}, status=status.HTTP_400_BAD_REQUEST
            )
        verification = _record_for(user)
        with transaction.atomic():
            verification.status = Verification.Status.REJECTED
            verification.reviewed_at = timezone.now()
            verification.reviewed_by = request.user
            verification.rejection_reason = reason[:2000]
            verification.save()
            if user.is_verified:
                User.objects.filter(pk=user.pk).update(is_verified=False)
                user.is_verified = False
        send_user_notification(
            user,
            title="Your verification needs changes",
            message=reason[:300],
            notification_type=Notification.NotificationType.SYSTEM,
            data={"type": "verification", "status": "rejected"},
        )
        emails.send_verification_rejected(user, verification.rejection_reason)
        return Response(build_record(user, verification, include_admin=True))
