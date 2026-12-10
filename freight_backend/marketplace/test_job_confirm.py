from django.contrib.auth import get_user_model
from django.urls import reverse
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from notifications.models import Notification

from .models import Bid, Load, Trip

User = get_user_model()


class JobConfirmTests(APITestCase):
    """After a shipper accepts an offer the driver answers Yes (confirm) or
    No (decline: the load goes back to the shipper, open again)."""

    def setUp(self):
        self.shipper = User.objects.create_user(
            username="ship", password="secret123", role="shipper")
        self.driver = User.objects.create_user(
            username="drv", password="secret123", role="driver")
        self.other = User.objects.create_user(
            username="drv2", password="secret123", role="driver")
        self.load = Load.objects.create(
            shipper=self.shipper, title="Maize", cargo_type="Grain",
            weight_kg=1000, required_truck_type="box", origin="Harare",
            destination="Bulawayo", pickup_date=timezone.now().date(),
            status=Load.Status.OPEN, is_searching=True)
        self.bid = Bid.objects.create(
            load=self.load, driver=self.driver, price=100, eta_hours=1)
        self.other_bid = Bid.objects.create(
            load=self.load, driver=self.other, price=120, eta_hours=2)
        self.client.force_authenticate(self.shipper)
        res = self.client.post(reverse("bid-accept", args=[self.bid.id]))
        self.assertEqual(res.status_code, status.HTTP_201_CREATED)
        self.trip = Trip.objects.get(bid=self.bid)
        self.client.force_authenticate(self.driver)

    def test_driver_is_told_to_confirm(self):
        n = Notification.objects.filter(user=self.driver).latest("id")
        self.assertEqual(n.notification_type, "bid_accepted")
        self.assertIn("confirm", n.message)

    def test_confirm_tells_shipper(self):
        res = self.client.post(reverse("trip-confirm", args=[self.trip.id]))
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.trip.refresh_from_db()
        self.assertEqual(self.trip.status, Trip.Status.ASSIGNED)
        self.assertTrue(Notification.objects.filter(
            user=self.shipper, title="Driver confirmed").exists())

    def test_decline_reopens_load_with_other_offers(self):
        res = self.client.post(reverse("trip-decline", args=[self.trip.id]))
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertEqual(res.data["status"], "cancelled")
        self.assertFalse(Trip.objects.filter(pk=self.trip.id).exists())
        self.load.refresh_from_db()
        self.bid.refresh_from_db()
        self.other_bid.refresh_from_db()
        self.assertEqual(self.load.status, Load.Status.OPEN)
        self.assertTrue(self.load.is_searching)
        self.assertEqual(self.bid.status, Bid.Status.WITHDRAWN)
        self.assertEqual(self.other_bid.status, Bid.Status.PENDING)
        self.assertTrue(Notification.objects.filter(
            user=self.shipper, title="Driver can't come").exists())
        # The shipper can now accept the other offer.
        self.client.force_authenticate(self.shipper)
        res = self.client.post(reverse("bid-accept", args=[self.other_bid.id]))
        self.assertEqual(res.status_code, status.HTTP_201_CREATED)

    def test_only_the_driver_can_answer(self):
        self.client.force_authenticate(self.other)
        for name in ("trip-confirm", "trip-decline"):
            res = self.client.post(reverse(name, args=[self.trip.id]))
            self.assertIn(res.status_code, (403, 404))

    def test_cannot_decline_after_pickup(self):
        self.trip.status = Trip.Status.PICKED_UP
        self.trip.save(update_fields=["status"])
        res = self.client.post(reverse("trip-decline", args=[self.trip.id]))
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
