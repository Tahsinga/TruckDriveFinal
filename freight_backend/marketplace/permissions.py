from rest_framework import permissions


class IsAdmin(permissions.BasePermission):
    message = "Only admins can perform this action."

    def has_permission(self, request, view):
        return bool(request.user and request.user.is_authenticated
                    and getattr(request.user, "role", "") == "admin")


class IsShipper(permissions.BasePermission):
    message = "Only shippers can perform this action."

    def has_permission(self, request, view):
        return bool(request.user and request.user.is_authenticated
                    and (request.user.is_shipper or request.user.role == "admin"))


class IsDriver(permissions.BasePermission):
    message = "Only drivers can perform this action."

    def has_permission(self, request, view):
        return bool(request.user and request.user.is_authenticated
                    and (request.user.is_driver or request.user.role == "admin"))


class IsOwnerOrReadOnly(permissions.BasePermission):
    """Object-level: only the owner can modify; everyone authenticated reads."""

    owner_field = "shipper"

    def has_object_permission(self, request, view, obj):
        if request.method in permissions.SAFE_METHODS:
            return True
        owner = getattr(obj, getattr(view, "owner_field", self.owner_field), None)
        return owner == request.user
