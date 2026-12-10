from django.conf import settings
from django.conf.urls.static import static
from django.contrib import admin
from django.contrib.staticfiles.urls import staticfiles_urlpatterns
from django.http import JsonResponse
from django.urls import include, path
from django.views.static import serve   # add this

from rest_framework.routers import DefaultRouter

from accounts.views import AdminUserListView, AdminUserViewSet, home
from marketplace.admin_api import (
    AdminAnnouncementViewSet, AdminLiveView, AdminPaymentViewSet, AdminRatingViewSet,
    AdminTripSearchView,
)
from marketplace.views import public_track_page
from messaging.views import ContactsView, MessagesView


def api_root(request):
    return JsonResponse({
        "auth": "/api/auth/",
        "users": "/api/users/",
        "loads": "/api/loads/",
        "bids": "/api/bids/",
        "trips": "/api/trips/",
        "vehicles": "/api/vehicles/",
        "messaging": "/api/messaging/",
        "calling": "/api/calling/",
        "track": "/track/<code>/",
        "admin": "/admin/",
    })

admin_router = DefaultRouter()
admin_router.register("users", AdminUserViewSet, basename="admin-users")
admin_router.register("payments", AdminPaymentViewSet, basename="admin-payments")
admin_router.register("ratings", AdminRatingViewSet, basename="admin-ratings")
admin_router.register("announcements", AdminAnnouncementViewSet, basename="admin-announcements")

urlpatterns = [
    path("", home, name="home"),
    path("api/admin/live/", AdminLiveView.as_view(), name="admin-live"),
    path("api/admin/trips/", AdminTripSearchView.as_view(), name="admin-trips"),
    path("api/", include("verification.urls")),
    path("api/admin/", include(admin_router.urls)),
    path("admin/", admin.site.urls),
    path("track/", public_track_page, name="public-track-page-empty"),
    path("track/<str:tracking_code>/", public_track_page, name="public-track-page"),
    path("api/auth/", include("accounts.urls")),
    path("api/user/<int:userId>/contacts", ContactsView.as_view(), name="user-contacts-singular"),
    path("api/users/<int:userId>/contacts", ContactsView.as_view(), name="user-contacts"),
    path("api/users/", AdminUserListView.as_view(), name="api-users"),
    path("api/", api_root, name="api-root"),
    path("api/messaging/", include("messaging.urls")),
    path("api/calling/", include("calling.urls")),
    path("api/", include("marketplace.urls")),
    path("api/", include("notifications.urls")),
]
if settings.DEBUG:
    urlpatterns += static(settings.STATIC_URL, document_root=settings.STATIC_ROOT)
    urlpatterns += staticfiles_urlpatterns()
    urlpatterns += static(settings.MEDIA_URL, document_root=settings.MEDIA_ROOT)