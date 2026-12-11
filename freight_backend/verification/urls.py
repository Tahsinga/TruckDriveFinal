from django.urls import path

from . import views

urlpatterns = [
    path("verification/", views.MyVerificationView.as_view(), name="my-verification"),
    path("verification/photos/", views.MyIdentityPhotoView.as_view(), name="my-verification-photo"),
    path("verification/vehicles/<int:vehicle_id>/photos/", views.MyVehiclePhotoView.as_view(),
         name="my-vehicle-photo"),
    path("verification/submit/", views.SubmitVerificationView.as_view(), name="my-verification-submit"),
    path("verification/fix/", views.FixVerificationView.as_view(), name="my-verification-fix"),
    path("verification/files/identity/<int:pk>/", views.IdentityFileView.as_view(),
         name="verification-file-identity"),
    path("verification/files/vehicle/<int:pk>/", views.VehicleFileView.as_view(),
         name="verification-file-vehicle"),
    path("admin/verifications/", views.AdminVerificationListView.as_view(), name="admin-verifications"),
    path("admin/verifications/<int:user_id>/", views.AdminVerificationDetailView.as_view(),
         name="admin-verification"),
    path("admin/verifications/<int:user_id>/ai-check/", views.AdminAiCheckView.as_view(),
         name="admin-verification-ai-check"),
    path("admin/verifications/<int:user_id>/approve/", views.AdminApproveView.as_view(),
         name="admin-verification-approve"),
    path("admin/verifications/<int:user_id>/reject/", views.AdminRejectView.as_view(),
         name="admin-verification-reject"),
]
