from rest_framework.routers import DefaultRouter

from django.urls import path

from .views import (
	MyRatingsView,
	BidViewSet,
	LoadViewSet,
	PresenceNearbyView,
	PresenceUpdateView,
	PublicTrackView,
	TripViewSet,
	VehicleViewSet,
	SystemConfigurationView,
)

router = DefaultRouter()
router.register("vehicles", VehicleViewSet, basename="vehicle")
router.register("loads", LoadViewSet, basename="load")
router.register("bids", BidViewSet, basename="bid")
router.register("trips", TripViewSet, basename="trip")

urlpatterns = [
	path("presence/update/", PresenceUpdateView.as_view(), name="presence-update"),
	path("presence/nearby/", PresenceNearbyView.as_view(), name="presence-nearby"),
	path("ratings/mine/", MyRatingsView.as_view(), name="my-ratings"),
	path("settings/", SystemConfigurationView.as_view(), name="system-settings"),
	path("track/<str:tracking_code>/", PublicTrackView.as_view(), name="public-track-api"),
] + router.urls
