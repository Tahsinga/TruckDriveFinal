from django.urls import path
from rest_framework.routers import DefaultRouter

from .views import CallEventViewSet, CallSessionViewSet, IceServersView

router = DefaultRouter()
router.register("sessions", CallSessionViewSet, basename="call-session")
router.register("events", CallEventViewSet, basename="call-event")

urlpatterns = [
    path("ice-servers/", IceServersView.as_view(), name="ice-servers"),
] + router.urls
