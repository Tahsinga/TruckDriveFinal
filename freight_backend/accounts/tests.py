from django.contrib.auth import get_user_model
from django.urls import reverse
from rest_framework import status
from rest_framework.test import APITestCase

User = get_user_model()


class AuthEndpointsTests(APITestCase):
    def test_register_endpoint_accepts_public_post_without_csrf(self):
        url = reverse("register")
        data = {
            "username": "newuser",
            "email": "newuser@example.com",
            "password": "securepass123",
            "first_name": "New",
            "last_name": "User",
            "role": "shipper",
        }

        self.client = self.client_class(enforce_csrf_checks=True)
        response = self.client.post(url, data, format="json")

        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertTrue(User.objects.filter(username="newuser").exists())

    def test_login_endpoint_returns_tokens_for_valid_credentials(self):
        User.objects.create_user(
            username="loginuser",
            email="loginuser@example.com",
            password="securepass123",
        )
        url = reverse("login")

        response = self.client.post(
            url,
            {"username": "loginuser", "password": "securepass123"},
            format="json",
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertIn("access", response.data)
        self.assertIn("refresh", response.data)
        self.assertEqual(response.data["user"]["username"], "loginuser")

    def test_profile_endpoint_returns_401_for_anonymous_request(self):
        url = reverse("profile")

        response = self.client.get(url)

        self.assertEqual(response.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_register_rejects_admin_role(self):
        response = self.client.post(
            reverse("register"),
            {"username": "sneaky", "password": "securepass123", "role": "admin"},
            format="json",
        )

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("role", response.data)
        self.assertFalse(User.objects.filter(username="sneaky").exists())


class AdminUserManagementTests(APITestCase):
    def setUp(self):
        self.admin = User.objects.create_superuser("boss", "boss@example.com", "securepass123")
        self.shipper = User.objects.create_user("shipco", password="securepass123", role="shipper")
        self.driver = User.objects.create_user("tendai", password="securepass123", role="driver",
                                               first_name="Tendai", license_number="LIC-998")
        self.url = reverse("admin-users-list")

    def test_superuser_gets_admin_role(self):
        self.assertEqual(self.admin.role, User.Role.ADMIN)

    def test_non_admin_is_forbidden(self):
        self.client.force_authenticate(self.driver)
        self.assertEqual(self.client.get(self.url).status_code, status.HTTP_403_FORBIDDEN)
        self.assertEqual(
            self.client.post(self.url, {"username": "x", "password": "securepass123",
                                        "role": "admin"}).status_code,
            status.HTTP_403_FORBIDDEN,
        )

    def test_list_filters_by_role_and_search(self):
        self.client.force_authenticate(self.admin)
        res = self.client.get(self.url, {"role": "driver,fleet_owner"})
        self.assertEqual([u["username"] for u in res.data["results"]], ["tendai"])
        res = self.client.get(self.url, {"search": "LIC-998"})
        self.assertEqual(res.data["count"], 1)

    def test_admin_creates_driver_and_they_can_log_in(self):
        self.client.force_authenticate(self.admin)
        res = self.client.post(self.url, {
            "username": "newdriver", "password": "securepass123", "role": "driver",
            "first_name": "Rudo", "phone": "+263771234567", "is_verified": True,
        }, format="json")
        self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)
        self.assertNotIn("password", res.data)
        user = User.objects.get(username="newdriver")
        self.assertTrue(user.is_verified)
        self.assertTrue(user.is_email_verified)
        self.assertIsNotNone(user.verified_at)

        self.client.force_authenticate(None)
        login = self.client.post(reverse("login"),
                                 {"username": "newdriver", "password": "securepass123"}, format="json")
        self.assertEqual(login.status_code, status.HTTP_200_OK)

    def test_multipart_create_is_active_and_patch_keeps_flags(self):
        # The web console submits FormData; omitted booleans must not become False.
        self.client.force_authenticate(self.admin)
        res = self.client.post(self.url, {
            "username": "formshipper", "password": "securepass123", "role": "shipper",
            "company_name": "Form Co",
        }, format="multipart")
        self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)
        user = User.objects.get(username="formshipper")
        self.assertTrue(user.is_active)
        self.assertTrue(user.is_email_verified)
        self.assertFalse(user.is_verified)

        User.objects.filter(pk=user.pk).update(is_verified=True)
        detail = reverse("admin-users-detail", args=[user.pk])
        res = self.client.patch(detail, {"phone": "+263771111111"}, format="multipart")
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        user.refresh_from_db()
        self.assertTrue(user.is_active)
        self.assertTrue(user.is_verified)
        self.assertEqual(user.phone, "+263771111111")

    def test_create_requires_password(self):
        self.client.force_authenticate(self.admin)
        res = self.client.post(self.url, {"username": "nopw", "role": "shipper"}, format="json")
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("password", res.data)

    def test_suspend_blocks_login_and_blank_password_keeps_old_one(self):
        self.client.force_authenticate(self.admin)
        detail = reverse("admin-users-detail", args=[self.shipper.pk])
        res = self.client.patch(detail, {"is_active": False, "password": ""}, format="json")
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.shipper.refresh_from_db()
        self.assertFalse(self.shipper.is_active)
        self.assertTrue(self.shipper.check_password("securepass123"))

        self.client.force_authenticate(None)
        login = self.client.post(reverse("login"),
                                 {"username": "shipco", "password": "securepass123"}, format="json")
        self.assertEqual(login.status_code, status.HTTP_401_UNAUTHORIZED)

    def test_admin_cannot_suspend_or_demote_self(self):
        self.client.force_authenticate(self.admin)
        detail = reverse("admin-users-detail", args=[self.admin.pk])
        self.assertEqual(self.client.patch(detail, {"is_active": False}, format="json").status_code,
                         status.HTTP_400_BAD_REQUEST)
        self.assertEqual(self.client.patch(detail, {"role": "shipper"}, format="json").status_code,
                         status.HTTP_400_BAD_REQUEST)

    def test_delete_account(self):
        from marketplace.models import Bid, Load, Rating, Trip
        detail = reverse("admin-users-detail", args=[self.driver.pk])
        self.client.force_authenticate(self.shipper)
        self.assertEqual(self.client.delete(detail).status_code, status.HTTP_403_FORBIDDEN)

        load = Load.objects.create(shipper=self.shipper, title="Maize", weight_kg=1000,
                                   origin="Harare", destination="Mutare", pickup_date="2030-01-01")
        bid = Bid.objects.create(load=load, driver=self.driver, price=100, eta_hours=5)
        trip = Trip.objects.create(load=load, bid=bid, driver=self.driver)
        self.client.force_authenticate(self.admin)
        # A trip in progress blocks it.
        info = self.client.get(detail + "deletion/").data
        self.assertIn("trip in progress", info["blocked"])
        self.assertEqual(info["trips"], 1)
        self.assertEqual(self.client.delete(detail).status_code, status.HTTP_409_CONFLICT)

        trip.status = Trip.Status.COMPLETED
        trip.save()
        Rating.objects.create(trip=trip, rater=self.driver, ratee=self.shipper, score=5)
        self.shipper.rating_count, self.shipper.rating_avg = 1, 5
        self.shipper.save()
        self.assertEqual(self.client.delete(detail).status_code, status.HTTP_204_NO_CONTENT)
        self.assertFalse(User.objects.filter(pk=self.driver.pk).exists())
        self.assertTrue(Load.objects.filter(pk=load.pk).exists())  # the shipper's load stays
        self.shipper.refresh_from_db()
        self.assertEqual(self.shipper.rating_count, 0)  # the deleted driver's rating went too

        mine = reverse("admin-users-detail", args=[self.admin.pk])
        self.assertEqual(self.client.delete(mine).status_code, status.HTTP_409_CONFLICT)
