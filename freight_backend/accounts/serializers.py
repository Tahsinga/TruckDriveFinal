from django.contrib.auth import get_user_model
from rest_framework import serializers
from rest_framework.exceptions import AuthenticationFailed
from rest_framework_simplejwt.serializers import TokenObtainPairSerializer

User = get_user_model()


class UserSerializer(serializers.ModelSerializer):
    class Meta:
        model = User
        fields = (
            "id", "username", "email", "first_name", "last_name",
            "role", "phone", "company_name", "is_verified", "is_email_verified",
            "national_id_number", "national_id_image",
            "license_number", "license_image", "license_expiry",
            "rating_avg", "rating_count", "created_at",
        )
        read_only_fields = (
            "is_verified",
            "is_email_verified",
            "rating_avg",
            "rating_count",
            "created_at",
        )


class RegisterSerializer(serializers.ModelSerializer):
    password = serializers.CharField(write_only=True, min_length=6)

    class Meta:
        model = User
        fields = (
            "id", "username", "email", "password", "first_name",
            "last_name", "role", "phone", "company_name",
            "national_id_number", "national_id_image",
            "license_number", "license_image", "license_expiry",
        )

    # Public self-registration may only create marketplace accounts. Admin
    # accounts are created by an existing admin from the web console
    # (AdminUserViewSet) or with `manage.py createsuperuser`.
    def to_internal_value(self, data):
        # Some app versions send fields they don't ask for as null; treat
        # those as not sent.
        if isinstance(data, dict) and not hasattr(data, "getlist"):
            data = {k: v for k, v in data.items() if v is not None}
        return super().to_internal_value(data)

    PUBLIC_ROLES = (User.Role.SHIPPER, User.Role.DRIVER, User.Role.FLEET_OWNER)

    def validate_role(self, value):
        if value not in self.PUBLIC_ROLES:
            raise serializers.ValidationError("You can't register with this role.")
        return value

    def create(self, validated_data):
        password = validated_data.pop("password")
        if validated_data.get("email"):
            validated_data["email"] = validated_data["email"].strip().lower()
        user = User(**validated_data)
        user.set_password(password)
        user.save()
        return user


class AdminUserSerializer(serializers.ModelSerializer):
    """Used by the admin web console to create and manage any account.

    Unlike RegisterSerializer it can set verification / suspension flags and
    any role, and the password is optional on update (blank = unchanged).
    """

    password = serializers.CharField(
        write_only=True, required=False, allow_blank=True, min_length=6
    )
    # Explicit defaults matter for multipart (FormData) requests: DRF reads an
    # omitted boolean in HTML form data as False, which would create every
    # account suspended. A declared default replaces that fallback, and
    # partial updates (PATCH) still leave omitted fields untouched.
    is_active = serializers.BooleanField(default=True)
    is_verified = serializers.BooleanField(default=False)
    # The admin vouches for accounts they create, so skip the email OTP step.
    is_email_verified = serializers.BooleanField(default=True)

    class Meta:
        model = User
        fields = (
            "id", "username", "email", "password", "first_name", "last_name",
            "role", "phone", "company_name",
            "is_verified", "verified_at", "is_active", "is_email_verified",
            "national_id_number", "national_id_image",
            "license_number", "license_image", "license_expiry",
            "rating_avg", "rating_count", "created_at", "last_login",
        )
        read_only_fields = (
            "verified_at", "rating_avg", "rating_count", "created_at", "last_login",
        )

    def validate_email(self, value):
        value = (value or "").strip().lower()
        if value:
            clash = User.objects.filter(email__iexact=value)
            if self.instance is not None:
                clash = clash.exclude(pk=self.instance.pk)
            if clash.exists():
                raise serializers.ValidationError("Another account already uses this email.")
        return value

    def validate(self, attrs):
        if self.instance is None and not attrs.get("password"):
            raise serializers.ValidationError({"password": "Set a password for the new account."})
        request = self.context.get("request")
        if self.instance is not None and request and self.instance.pk == request.user.pk:
            if attrs.get("is_active") is False:
                raise serializers.ValidationError({"is_active": "You can't suspend your own account."})
            if "role" in attrs and attrs["role"] != self.instance.role:
                raise serializers.ValidationError({"role": "You can't change your own role."})
        return attrs

    def create(self, validated_data):
        password = validated_data.pop("password")
        user = User(**validated_data)
        user.set_password(password)
        user.save()
        return user

    def update(self, instance, validated_data):
        password = validated_data.pop("password", "")
        for field, value in validated_data.items():
            setattr(instance, field, value)
        if password:
            instance.set_password(password)
        instance.save()
        return instance


class CustomTokenObtainPairSerializer(TokenObtainPairSerializer):
    """Adds user identity + role to the login response so the client can
    route to the correct flow without an extra call."""

    @classmethod
    def get_token(cls, user):
        token = super().get_token(user)
        token["role"] = user.role
        token["username"] = user.username
        return token

    def validate(self, attrs):
        data = super().validate(attrs)
        data["user"] = UserSerializer(self.user).data
        return data
