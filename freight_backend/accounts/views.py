from django.contrib.auth import get_user_model
from django.contrib.auth.tokens import default_token_generator
from django.utils.encoding import force_bytes, force_str
from django.utils.http import urlsafe_base64_decode, urlsafe_base64_encode
from django.urls import reverse
from django.utils.decorators import method_decorator
from django.views.decorators.csrf import csrf_exempt
from rest_framework import generics, permissions
from rest_framework.exceptions import PermissionDenied
from rest_framework.throttling import ScopedRateThrottle
from rest_framework_simplejwt.views import TokenObtainPairView
from django.shortcuts import render
from django.utils.decorators import method_decorator
from django.views.decorators.csrf import csrf_exempt
from config.emails import send_otp_verification, send_password_reset
from rest_framework import status
from rest_framework.views import APIView
from rest_framework.response import Response
User = get_user_model()

from django.db.models import Q
from rest_framework import viewsets
from rest_framework.decorators import action
from rest_framework.pagination import PageNumberPagination

from marketplace.permissions import IsAdmin

from .serializers import (
    AdminUserSerializer,
    CustomTokenObtainPairSerializer,
    RegisterSerializer,
    UserSerializer,
)

def home(request):
    return render(request, "dashboard.html")


class ResendOTPView(APIView):
    permission_classes = [permissions.AllowAny]
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "auth"

    def post(self, request):
        email = (request.data.get("email") or "").strip().lower()
        if not email:
            return Response(
                {"detail": "email is required."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        users = User.objects.filter(email__iexact=email).order_by("id")
        if not users.exists():
            return Response({"detail": "User not found."}, status=status.HTTP_404_NOT_FOUND)

        user = users.filter(is_email_verified=False).first() or users.first()
        if user.is_email_verified:
            return Response({"detail": "Email already verified."}, status=status.HTTP_200_OK)

        otp_code = user.generate_otp()
        send_otp_verification(user, otp_code)
        return Response({"detail": "OTP resent."}, status=status.HTTP_200_OK)
class VerifyEmailView(APIView):
    permission_classes = [permissions.AllowAny]
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "auth"

    def post(self, request):
        
        email = (request.data.get("email") or "").strip().lower()
        code = (request.data.get("otp_code") or "").strip()
        if not email or not code:
            return Response(
                {"detail": "email and otp_code are required."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        users = User.objects.filter(email__iexact=email).order_by("id")
        if not users.exists():
            return Response({"detail": "User not found."}, status=status.HTTP_404_NOT_FOUND)

        user = users.filter(is_email_verified=False).first() or users.first()
        if user.is_email_verified:
            return Response({"detail": "Email already verified."}, status=status.HTTP_200_OK)

        if not user.is_otp_valid(code):
            return Response({"detail": "Invalid or expired code."}, status=status.HTTP_400_BAD_REQUEST)

        user.is_email_verified = True
        user.otp_code = None
        user.otp_created_at = None
        user.save(update_fields=["is_email_verified", "otp_code", "otp_created_at"])

        return Response({"detail": "Email verified successfully."}, status=status.HTTP_200_OK)


@method_decorator(csrf_exempt, name="dispatch")
class ForgotPasswordView(APIView):
    permission_classes = [permissions.AllowAny]
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "auth"

    def post(self, request):
        email = (request.data.get("email") or "").strip().lower()
        if not email:
            return Response(
                {"detail": "email is required."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        user = User.objects.filter(email__iexact=email).first()
        if user:
            uid = urlsafe_base64_encode(force_bytes(user.pk))
            token = default_token_generator.make_token(user)
            reset_path = reverse("reset-password")
            reset_url = request.build_absolute_uri(
                f"{reset_path}?uid={uid}&token={token}"
            )
            send_password_reset(user, reset_url)

        # Keep response generic to avoid account enumeration.
        return Response(
            {"detail": "If that email exists, a reset link was sent."},
            status=status.HTTP_200_OK,
        )


@method_decorator(csrf_exempt, name="dispatch")
class ResetPasswordView(APIView):
    permission_classes = [permissions.AllowAny]
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "auth"

    def get(self, request):
        uid = (request.GET.get("uid") or "").strip()
        token = (request.GET.get("token") or "").strip()
        user = self._get_user(uid)
        valid = user is not None and default_token_generator.check_token(user, token)
        return render(
            request,
            "reset_password_form.html",
            {
                "uid": uid,
                "token": token,
                "is_valid": valid,
                "error": None,
                "success": None,
            },
        )

    def post(self, request):
        uid = (request.data.get("uid") or "").strip()
        token = (request.data.get("token") or "").strip()
        new_password = (request.data.get("new_password") or "").strip()
        confirm_password = (request.data.get("confirm_password") or "").strip()

        user = self._get_user(uid)
        if user is None or not default_token_generator.check_token(user, token):
            return render(
                request,
                "reset_password_form.html",
                {
                    "uid": uid,
                    "token": token,
                    "is_valid": False,
                    "error": "This reset link is invalid or has expired.",
                    "success": None,
                },
            )

        if len(new_password) < 6:
            return render(
                request,
                "reset_password_form.html",
                {
                    "uid": uid,
                    "token": token,
                    "is_valid": True,
                    "error": "Password must be at least 6 characters.",
                    "success": None,
                },
            )

        if new_password != confirm_password:
            return render(
                request,
                "reset_password_form.html",
                {
                    "uid": uid,
                    "token": token,
                    "is_valid": True,
                    "error": "Passwords do not match.",
                    "success": None,
                },
            )

        user.set_password(new_password)
        user.save(update_fields=["password"])

        return render(
            request,
            "reset_password_form.html",
            {
                "uid": uid,
                "token": token,
                "is_valid": False,
                "error": None,
                "success": "Password updated successfully. You can return to the app and sign in.",
            },
        )

    def _get_user(self, uid):
        if not uid:
            return None
        try:
            user_id = force_str(urlsafe_base64_decode(uid))
            return User.objects.get(pk=user_id)
        except (TypeError, ValueError, OverflowError, User.DoesNotExist):
            return None

@method_decorator(csrf_exempt, name="dispatch")
class RegisterView(generics.CreateAPIView):
    queryset = User.objects.all()
    serializer_class = RegisterSerializer
    permission_classes = [permissions.AllowAny]
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "auth"

    def perform_create(self, serializer):
        user = serializer.save()
        otp_code = user.generate_otp()
        send_otp_verification(user, otp_code)


@method_decorator(csrf_exempt, name="dispatch")
class LoginView(TokenObtainPairView):
    serializer_class = CustomTokenObtainPairSerializer
    permission_classes = [permissions.AllowAny]
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "auth"


class ProfileView(generics.RetrieveUpdateAPIView):
    serializer_class = UserSerializer
    permission_classes = [permissions.IsAuthenticated]

    def get_object(self):
        return self.request.user

    @method_decorator(csrf_exempt, name="dispatch")
    def patch(self, request, *args, **kwargs):
        """Allows updating profile fields."""
        return self.partial_update(request, *args, **kwargs)


class ChangePasswordView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request):
        old_password = request.data.get("old_password")
        new_password = request.data.get("new_password")

        if not old_password or not new_password:
            return Response(
                {"detail": "Both old and new passwords are required."},
                status=status.HTTP_400_BAD_REQUEST
            )

        user = request.user
        if not user.check_password(old_password):
            return Response(
                {"detail": "Incorrect old password."},
                status=status.HTTP_400_BAD_REQUEST
            )

        if len(new_password) < 6:
            return Response(
                {"detail": "New password must be at least 6 characters."},
                status=status.HTTP_400_BAD_REQUEST
            )

        user.set_password(new_password)
        user.save()
        return Response({"detail": "Password changed successfully."}, status=status.HTTP_200_OK)


class AdminUserListView(generics.ListAPIView):
    queryset = User.objects.all()
    serializer_class = UserSerializer
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request, *args, **kwargs):
        if not getattr(request.user, "is_admin", False):
            raise PermissionDenied("Only admins can access this endpoint.")
        return super().get(request, *args, **kwargs)


class AdminUserPagination(PageNumberPagination):
    page_size = 25
    page_size_query_param = "page_size"
    max_page_size = 200


class AdminUserViewSet(viewsets.ModelViewSet):
    """Admin console account management: /api/admin/users/

    Query params:
      role=driver,fleet_owner   comma-separated roles
      search=...                username / name / email / phone / company
      is_verified=true|false
      is_active=true|false
    Suspending (is_active=false) keeps everything. DELETE removes the account
    and everything that hangs off it; GET .../deletion/ says what that is.
    """

    serializer_class = AdminUserSerializer
    permission_classes = [IsAdmin]
    pagination_class = AdminUserPagination
    http_method_names = ["get", "post", "patch", "delete", "head", "options"]

    @action(detail=True, methods=["get"])
    def deletion(self, request, pk=None):
        """What deleting this account would remove, and whether it may be deleted now."""
        from .deletion import impact
        return Response(impact(self.get_object(), request.user))

    def destroy(self, request, *args, **kwargs):
        from .deletion import delete_account, impact
        user = self.get_object()
        info = impact(user, request.user)
        if info["blocked"]:
            return Response({"detail": info["blocked"]}, status=status.HTTP_409_CONFLICT)
        delete_account(user)
        return Response(status=status.HTTP_204_NO_CONTENT)

    def get_queryset(self):
        qs = User.objects.all().order_by("-created_at", "-id")
        p = self.request.query_params
        roles = [r for r in (p.get("role") or "").split(",") if r]
        if roles:
            qs = qs.filter(role__in=roles)
        for flag in ("is_verified", "is_active"):
            val = (p.get(flag) or "").lower()
            if val in ("true", "false"):
                qs = qs.filter(**{flag: val == "true"})
        term = (p.get("search") or "").strip()
        if term:
            qs = qs.filter(
                Q(username__icontains=term) | Q(first_name__icontains=term)
                | Q(last_name__icontains=term) | Q(email__icontains=term)
                | Q(phone__icontains=term) | Q(company_name__icontains=term)
                | Q(license_number__icontains=term)
                | Q(national_id_number__icontains=term)
            )
        return qs

