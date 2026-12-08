from django.urls import path, include
from rest_framework.routers import DefaultRouter
from .views import NotificationViewSet, RegisterDeviceView, UnregisterDeviceView

router = DefaultRouter()
router.register(r"notifications", NotificationViewSet, basename="notification")

urlpatterns = [
    path("notifications/register-device/", RegisterDeviceView.as_view(), name="register-device"),
    path("notifications/unregister-device/", UnregisterDeviceView.as_view(), name="unregister-device"),
    path("", include(router.urls)),
]
