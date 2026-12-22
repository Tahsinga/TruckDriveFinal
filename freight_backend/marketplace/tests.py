from django.contrib.auth import get_user_model
from django.urls import reverse
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase

from .models import Load

User = get_user_model()


class LoadSessionTests(APITestCase):
    def setUp(self):
        self.shipper = User.objects.create_user(
            username="shipper", password="secret123", role="shipper"
        )
        self.driver = User.objects.create_user(
            username="driver", password="secret123", role="driver"
        )

    def test_driver_sees_only_open_searching_loads(self):
        Load.objects.create(
            shipper=self.shipper,
            title="Active request",
            cargo_type="Furniture",
            weight_kg=3500,
            required_truck_type="box",
            origin="Harare",
            destination="Bulawayo",
            pickup_date=timezone.now().date(),
            status=Load.Status.OPEN,
            is_searching=True,
        )
        Load.objects.create(
            shipper=self.shipper,
            title="Hidden request",
            cargo_type="Furniture",
            weight_kg=3500,
            required_truck_type="box",
            origin="Harare",
            destination="Bulawayo",
            pickup_date=timezone.now().date(),
            status=Load.Status.OPEN,
            is_searching=False,
        )

        self.client.force_authenticate(self.driver)
        response = self.client.get(reverse("load-list"))

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        ids = [item["id"] for item in response.data["results"]]
        self.assertEqual(ids, [1])

    def test_cancel_action_removes_load_from_driver_list(self):
        load = Load.objects.create(
            shipper=self.shipper,
            title="Request to cancel",
            cargo_type="Furniture",
            weight_kg=3500,
            required_truck_type="box",
            origin="Harare",
            destination="Bulawayo",
            pickup_date=timezone.now().date(),
            status=Load.Status.OPEN,
            is_searching=True,
        )

        self.client.force_authenticate(self.shipper)
        cancel_url = reverse("load-cancel", kwargs={"pk": load.pk})
        response = self.client.patch(cancel_url)

        self.assertEqual(response.status_code, status.HTTP_200_OK)

        self.client.force_authenticate(self.driver)
        response = self.client.get(reverse("load-list"))

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["results"], [])


class OneLoadAtATimeTests(APITestCase):
    """A driver on an active trip can't bid or be accepted for another load;
    shippers are not limited."""

    def setUp(self):
        from .models import Bid, Trip  # noqa: F401  (used below)

        self.shipper = User.objects.create_user(
            username="ship", password="secret123", role="shipper"
        )
        self.driver = User.objects.create_user(
            username="drv", password="secret123", role="driver"
        )
        self.other_driver = User.objects.create_user(
            username="drv2", password="secret123", role="driver"
        )

    def _load(self, title):
        return Load.objects.create(
            shipper=self.shipper,
            title=title,
            cargo_type="Furniture",
            weight_kg=1000,
            required_truck_type="box",
            origin="Harare",
            destination="Bulawayo",
            pickup_date=timezone.now().date(),
            status=Load.Status.OPEN,
            is_searching=True,
        )

    def _give_driver_active_trip(self, driver):
        from .models import Bid, Trip

        load = self._load("Busy load")
        bid = Bid.objects.create(load=load, driver=driver, price=100, eta_hours=1)
        load.status = Load.Status.ASSIGNED
        load.save(update_fields=["status"])
        return Trip.objects.create(load=load, bid=bid, driver=driver)

    def test_busy_driver_cannot_bid(self):
        self._give_driver_active_trip(self.driver)
        load = self._load("Second load")
        self.client.force_authenticate(self.driver)
        res = self.client.post(
            reverse("bid-list"), {"load": load.id, "price": "50", "eta_hours": 2}
        )
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)

    def test_free_driver_can_bid(self):
        load = self._load("Open load")
        self.client.force_authenticate(self.driver)
        res = self.client.post(
            reverse("bid-list"), {"load": load.id, "price": "50", "eta_hours": 2}
        )
        self.assertEqual(res.status_code, status.HTTP_201_CREATED)

    def test_cannot_accept_bid_from_driver_who_became_busy(self):
        from .models import Bid

        load = self._load("Open load")
        bid = Bid.objects.create(load=load, driver=self.driver, price=80, eta_hours=2)
        self._give_driver_active_trip(self.driver)
        self.client.force_authenticate(self.shipper)
        res = self.client.post(reverse("bid-accept", args=[bid.id]))
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        load.refresh_from_db()
        self.assertEqual(load.status, Load.Status.OPEN)

    def test_driver_free_again_after_delivery(self):
        from .models import Trip

        trip = self._give_driver_active_trip(self.driver)
        trip.status = Trip.Status.DELIVERED
        trip.save(update_fields=["status"])
        load = self._load("Next load")
        self.client.force_authenticate(self.driver)
        res = self.client.post(
            reverse("bid-list"), {"load": load.id, "price": "50", "eta_hours": 2}
        )
        self.assertEqual(res.status_code, status.HTTP_201_CREATED)

    def test_shipper_can_post_while_a_trip_is_running(self):
        self._give_driver_active_trip(self.driver)
        self.client.force_authenticate(self.shipper)
        res = self.client.post(
            reverse("load-list"),
            {
                "title": "Another load",
                "cargo_type": "Grain",
                "weight_kg": "2000",
                "required_truck_type": "box",
                "origin": "Harare",
                "destination": "Mutare",
                "pickup_date": timezone.now().date().isoformat(),
            },
        )
        self.assertEqual(res.status_code, status.HTTP_201_CREATED, res.data)


class MapVisibilityTests(APITestCase):
    """Shippers see drivers (never themselves or other shippers); drivers see
    shippers' requests, not other drivers."""

    def setUp(self):
        from . import views

        views._DRIVER_PRESENCE.clear()
        self.views = views
        self.shipper = User.objects.create_user(username="s1", password="x", role="shipper")
        self.shipper2 = User.objects.create_user(username="s2", password="x", role="shipper")
        self.driver = User.objects.create_user(username="d1", password="x", role="driver")
        self.driver2 = User.objects.create_user(username="d2", password="x", role="driver")

    def _ping(self, user, lat=-17.83, lng=31.05, online=True):
        self.client.force_authenticate(user)
        return self.client.post(
            reverse("presence-update"), {"lat": lat, "lng": lng, "is_online": online}, format="json"
        )

    def _nearby(self, user):
        self.client.force_authenticate(user)
        return self.client.get(reverse("presence-nearby"), {"lat": -17.83, "lng": 31.05})

    def test_shipper_sees_only_drivers_not_itself(self):
        self._ping(self.shipper)   # the map sends this for every user
        self._ping(self.shipper2)
        self._ping(self.driver)
        res = self._nearby(self.shipper)
        self.assertEqual(res.data["type"], "drivers")
        self.assertEqual([r["id"] for r in res.data["results"]], [self.driver.id])

    def test_shipper_location_is_not_stored_as_driver(self):
        res = self._ping(self.shipper)
        self.assertFalse(res.data["stored"])
        self.assertNotIn(self.shipper.id, self.views._DRIVER_PRESENCE)

    def test_driver_sees_requests_not_drivers(self):
        self._ping(self.driver2)
        Load.objects.create(
            shipper=self.shipper, title="Req", cargo_type="x", weight_kg=10,
            required_truck_type="box", origin="A", destination="B",
            origin_lat=-17.83, origin_lng=31.05,
            pickup_date=timezone.now().date(), status=Load.Status.OPEN, is_searching=True,
        )
        res = self._nearby(self.driver)
        self.assertEqual(res.data["type"], "loads")
        self.assertEqual(len(res.data["results"]), 1)
        self.assertEqual(res.data["results"][0]["title"], "Req")

    def test_driver_who_stopped_updating_disappears(self):
        from datetime import timedelta

        self._ping(self.driver)
        self.views._DRIVER_PRESENCE[self.driver.id]["updated_at"] -= timedelta(minutes=5)
        self.assertEqual(self._nearby(self.shipper).data["results"], [])

    def test_offline_driver_hidden(self):
        self._ping(self.driver, online=False)
        self.assertEqual(self._nearby(self.shipper).data["results"], [])


class TripRatingTests(APITestCase):
    def setUp(self):
        from .models import Bid, Trip

        self.shipper = User.objects.create_user(username="rs", password="x", role="shipper")
        self.driver = User.objects.create_user(username="rd", password="x", role="driver")
        self.trips = []
        for i in range(2):
            load = Load.objects.create(
                shipper=self.shipper, title=f"L{i}", cargo_type="x", weight_kg=10,
                required_truck_type="box", origin="A", destination="B",
                pickup_date=timezone.now().date(), status=Load.Status.DELIVERED,
            )
            bid = Bid.objects.create(load=load, driver=self.driver, price=50, eta_hours=1)
            self.trips.append(Trip.objects.create(
                load=load, bid=bid, driver=self.driver, status=Trip.Status.DELIVERED,
            ))
        self.client.force_authenticate(self.shipper)

    def _rate(self, trip, score, comment=""):
        return self.client.post(
            reverse("trip-rate", args=[trip.id]), {"score": score, "comment": comment}, format="json"
        )

    def test_rating_updates_driver_average(self):
        self.assertEqual(self._rate(self.trips[0], 5).status_code, 201)
        self.assertEqual(self._rate(self.trips[1], 4, "On time").status_code, 201)
        self.driver.refresh_from_db()
        self.assertEqual(self.driver.rating_count, 2)
        self.assertEqual(float(self.driver.rating_avg), 4.5)

    def test_trip_shows_my_rating(self):
        self._rate(self.trips[0], 3)
        res = self.client.get(reverse("trip-detail", args=[self.trips[0].id]))
        self.assertEqual(res.data["my_rating"], 3)
        res = self.client.get(reverse("trip-detail", args=[self.trips[1].id]))
        self.assertIsNone(res.data["my_rating"])

    def test_admin_sees_both_ratings_on_the_trip(self):
        self._rate(self.trips[0], 4, "Careful driver")
        res = self.client.get(reverse("trip-detail", args=[self.trips[0].id]))
        self.assertIsNone(res.data["ratings"])  # people only see their own stars
        admin = User.objects.create_user("boss", password="x", role="admin")
        self.client.force_authenticate(admin)
        res = self.client.get(reverse("trip-detail", args=[self.trips[0].id]))
        self.assertEqual(res.status_code, 200)
        self.assertEqual([(r["rater"], r["ratee"], r["score"], r["comment"]) for r in res.data["ratings"]],
                         [(self.shipper.id, self.driver.id, 4, "Careful driver")])
        self.assertEqual(res.data["load_detail"]["shipper_detail"]["id"], self.shipper.id)

    def test_only_once_per_trip(self):
        self._rate(self.trips[0], 5)
        self.assertEqual(self._rate(self.trips[0], 1).status_code, 400)

    def test_not_before_delivery(self):
        from .models import Trip

        t = self.trips[0]
        t.status = Trip.Status.IN_TRANSIT
        t.save(update_fields=["status"])
        self.assertEqual(self._rate(t, 5).status_code, 400)

    def test_score_must_be_1_to_5(self):
        self.assertEqual(self._rate(self.trips[0], 0).status_code, 400)
        self.assertEqual(self._rate(self.trips[0], 6).status_code, 400)


class MyRatingsTests(TripRatingTests):
    def test_driver_sees_their_ratings(self):
        self._rate(self.trips[0], 5, "On time")
        self._rate(self.trips[1], 3)
        self.client.force_authenticate(self.driver)
        res = self.client.get(reverse("my-ratings"))
        self.assertEqual(res.status_code, 200)
        self.assertEqual(res.data["count"], 2)
        self.assertEqual(res.data["average"], 4.0)
        self.assertEqual(res.data["stars"]["5"], 1)
        self.assertEqual(res.data["stars"]["3"], 1)
        self.assertEqual(res.data["reviews"][0]["from"], "rs")
        self.assertIn(res.data["reviews"][0]["comment"], ("On time", ""))
