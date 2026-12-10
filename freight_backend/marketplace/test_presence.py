from datetime import timedelta

from django.contrib.auth import get_user_model
from django.utils import timezone
from rest_framework.test import APITestCase

from . import views

User = get_user_model()


class PresenceTests(APITestCase):
    """Drivers' trucks on shippers' maps: facing their phone's direction,
    and gone quickly once the driver is off work or the app stops."""

    def setUp(self):
        views._DRIVER_PRESENCE.clear()
        self.addCleanup(views._DRIVER_PRESENCE.clear)
        self.driver = User.objects.create_user(
            username="drv", password="secret123", role="driver")
        self.shipper = User.objects.create_user(
            username="ship", password="secret123", role="shipper")

    def _update(self, **data):
        self.client.force_authenticate(self.driver)
        body = {"lat": -17.83, "lng": 31.05, "is_online": True, **data}
        return self.client.post("/api/presence/update/", body, format="json")

    def _nearby(self):
        self.client.force_authenticate(self.shipper)
        res = self.client.get(
            "/api/presence/nearby/", {"lat": -17.83, "lng": 31.05})
        return res.data["results"]

    def test_heading_is_shared(self):
        self._update(heading=370)
        [row] = self._nearby()
        self.assertEqual(row["heading"], 10)

    def test_no_heading_is_none(self):
        self._update()
        [row] = self._nearby()
        self.assertIsNone(row["heading"])

    def test_off_work_driver_disappears_at_once(self):
        self._update()
        self._update(is_online=False)
        self.assertEqual(self._nearby(), [])

    def test_silent_driver_disappears_within_a_minute(self):
        self._update()
        views._DRIVER_PRESENCE[self.driver.id]["updated_at"] = (
            timezone.now() - timedelta(seconds=50))
        self.assertEqual(self._nearby(), [])
