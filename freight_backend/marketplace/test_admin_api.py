from datetime import timedelta
from decimal import Decimal
from unittest import mock

from django.contrib.auth import get_user_model
from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from marketplace import views as mviews
from marketplace.models import Bid, Load, Payment, Rating, SystemConfiguration, Trip
from notifications.models import Announcement, Notification

User = get_user_model()


def _rows(data):
    return data["results"] if isinstance(data, dict) else data


@mock.patch("marketplace.admin_api.send_user_notification")
class AdminApiTests(TestCase):
    def setUp(self):
        self.admin = User.objects.create_superuser("boss", password="x")
        self.driver = User.objects.create_user("drv", password="x", role="driver", first_name="Tendai")
        self.shipper = User.objects.create_user("shp", password="x", role="shipper", company_name="AgriCo")
        load = Load.objects.create(shipper=self.shipper, title="Maize", origin="Harare",
                                   destination="Bulawayo", budget=500,
                                   cargo_type="grain", weight_kg=1000, required_truck_type="flatbed",
                                   pickup_date=timezone.now().date())
        bid = Bid.objects.create(load=load, driver=self.driver, price=450, eta_hours=5)
        self.trip = Trip.objects.create(load=load, bid=bid, driver=self.driver,
                                        status=Trip.Status.IN_TRANSIT, current_lat=-18.0, current_lng=31.0)
        self.payment = Payment.objects.create(trip=self.trip, amount=Decimal("450"),
                                              method="ecocash", status=Payment.Status.ESCROW)
        self.api = APIClient()
        self.api.force_authenticate(self.admin)

    def test_non_admin_is_refused(self, _n):
        c = APIClient(); c.force_authenticate(self.shipper)
        for url in ("/api/admin/payments/", "/api/admin/ratings/", "/api/admin/live/",
                    "/api/admin/announcements/"):
            self.assertEqual(c.get(url).status_code, 403, url)

    def test_payments_list_summary_release_refund(self, notify):
        rows = _rows(self.api.get("/api/admin/payments/?search=maize").data)
        self.assertEqual(rows[0]["load_title"], "Maize")
        self.assertEqual(rows[0]["driver"]["username"], "drv")
        self.assertEqual(self.api.get("/api/admin/payments/summary/").data["escrow"]["count"], 1)

        res = self.api.post(f"/api/admin/payments/{self.payment.id}/release/")
        self.assertEqual(res.status_code, 200)
        self.assertEqual(res.data["status"], "released")
        self.assertEqual(notify.call_count, 2)                 # driver + shipper told
        # Already released: can't refund or release again.
        self.assertEqual(self.api.post(f"/api/admin/payments/{self.payment.id}/refund/").status_code, 400)

    def test_refund_from_escrow(self, _n):
        res = self.api.post(f"/api/admin/payments/{self.payment.id}/refund/")
        self.assertEqual(res.data["status"], "refunded")

    def test_deleting_rating_recomputes_average(self, _n):
        self.trip.status = Trip.Status.COMPLETED; self.trip.save()
        r = Rating.objects.create(trip=self.trip, rater=self.shipper, ratee=self.driver, score=1, comment="rude")
        self.driver.rating_avg, self.driver.rating_count = 1, 1
        self.driver.save()
        self.assertEqual(_rows(self.api.get("/api/admin/ratings/?score=1").data)[0]["comment"], "rude")
        self.assertEqual(self.api.delete(f"/api/admin/ratings/{r.id}/").status_code, 204)
        self.driver.refresh_from_db()
        self.assertEqual(self.driver.rating_count, 0)
        self.assertEqual(self.driver.rating_avg, 0)

    def test_settings_edit_admin_only(self, _n):
        res = self.api.patch("/api/settings/", {"fuel_price_usd": "1.80"}, format="json")
        self.assertEqual(res.status_code, 200)
        self.assertEqual(SystemConfiguration.get_settings().fuel_price_usd, Decimal("1.80"))
        c = APIClient(); c.force_authenticate(self.driver)
        self.assertEqual(c.patch("/api/settings/", {"fuel_price_usd": "9"}, format="json").status_code, 403)

    def test_live_map_lists_online_drivers_and_trips(self, _n):
        mviews._DRIVER_PRESENCE[self.driver.id] = {
            "id": self.driver.id, "lat": -17.8, "lng": 31.05, "is_online": True,
            "username": "drv", "updated_at": timezone.now(),
        }
        stale = User.objects.create_user("old", password="x", role="driver")
        mviews._DRIVER_PRESENCE[stale.id] = {
            "id": stale.id, "lat": 0, "lng": 0, "is_online": True, "username": "old",
            "updated_at": timezone.now() - timedelta(minutes=10),
        }
        try:
            data = self.api.get("/api/admin/live/").data
        finally:
            mviews._DRIVER_PRESENCE.clear()
        self.assertEqual([d["id"] for d in data["drivers"]], [self.driver.id])
        self.assertEqual(data["drivers"][0]["trip_id"], self.trip.id)
        self.assertEqual(data["trips"][0]["title"], "Maize")

    def test_trip_search_for_live_map(self, _n):
        load2 = Load.objects.create(shipper=self.shipper, title="Cement", origin="Gweru",
                                    destination="Mutare", budget=300, cargo_type="bags", weight_kg=500,
                                    required_truck_type="flatbed", pickup_date=timezone.now().date())
        bid2 = Bid.objects.create(load=load2, driver=self.driver, price=280, eta_hours=4)
        done = Trip.objects.create(load=load2, bid=bid2, driver=self.driver, status=Trip.Status.COMPLETED)
        rows = self.api.get("/api/admin/trips/").data["results"]          # default: active only
        self.assertEqual([r["id"] for r in rows], [self.trip.id])
        self.assertEqual(rows[0]["shipper"]["name"], "AgriCo")
        all_ids = [r["id"] for r in self.api.get("/api/admin/trips/?scope=all").data["results"]]
        self.assertEqual(all_ids, [done.id, self.trip.id])
        self.assertEqual(self.api.get("/api/admin/trips/?scope=all&search=tendai").data["count"], 2)
        self.assertEqual(self.api.get("/api/admin/trips/?scope=all&search=nowhere").data["count"], 0)
        self.assertEqual(self.api.get(f"/api/admin/trips/?scope=all&search=%23{done.id}").data["count"], 1)
        c = APIClient(); c.force_authenticate(self.driver)
        self.assertEqual(c.get("/api/admin/trips/").status_code, 403)

    @mock.patch("notifications.utils.send_push_to_users")
    def test_announcement_reaches_audience(self, push, _n):
        User.objects.create_user("gone", password="x", role="driver", is_active=False)
        res = self.api.post("/api/admin/announcements/", {
            "title": "Fuel strike", "message": "Expect delays on the Beitbridge road.",
            "audience": "drivers"}, format="json")
        self.assertEqual(res.status_code, 201, res.data)
        self.assertEqual(Announcement.objects.get().recipients, 1)   # only the active driver
        n = Notification.objects.get(title="Fuel strike")
        self.assertEqual(n.user, self.driver)
        self.assertTrue(n.data["important"])
        push.assert_called_once()
        self.assertEqual(self.api.post("/api/admin/announcements/", {
            "title": " ", "message": "x", "audience": "drivers"}, format="json").status_code, 400)
