from django.contrib.auth import get_user_model
from django.test import TestCase
from rest_framework.test import APIClient

from marketplace.models import Vehicle

User = get_user_model()


class AdminVehicleTests(TestCase):
    def setUp(self):
        self.admin = User.objects.create_superuser("boss", password="x")
        self.driver = User.objects.create_user("tendai", password="x", role="driver",
                                               first_name="Tendai")
        self.shipper = User.objects.create_user("shipco", password="x", role="shipper")
        self.api = APIClient()
        self.api.force_authenticate(self.admin)
        self.body = {"truck_type": "flatbed", "plate_number": " aeb 1234 ",
                     "capacity_tonnes": "30"}

    def test_admin_adds_truck_for_driver(self):
        res = self.api.post("/api/vehicles/", {**self.body, "owner": self.driver.id}, format="json")
        self.assertEqual(res.status_code, 201, res.data)
        self.assertEqual(res.data["owner"], self.driver.id)
        self.assertEqual(res.data["owner_detail"]["username"], "tendai")
        self.assertEqual(res.data["plate_number"], "AEB 1234")

    def test_admin_must_pick_a_driver_owner(self):
        self.assertEqual(self.api.post("/api/vehicles/", self.body, format="json").status_code, 400)
        res = self.api.post("/api/vehicles/", {**self.body, "owner": self.shipper.id}, format="json")
        self.assertEqual(res.status_code, 400)
        self.assertIn("owner", res.data)

    def test_driver_cannot_assign_someone_else(self):
        c = APIClient(); c.force_authenticate(self.driver)
        other = User.objects.create_user("other", password="x", role="driver")
        res = c.post("/api/vehicles/", {**self.body, "owner": other.id}, format="json")
        self.assertEqual(res.status_code, 201, res.data)
        self.assertEqual(Vehicle.objects.get().owner, self.driver)

    def test_admin_search_and_filters(self):
        Vehicle.objects.create(owner=self.driver, truck_type="tipper", plate_number="AAA1",
                               capacity_tonnes=10, is_active=False)
        Vehicle.objects.create(owner=self.driver, truck_type="flatbed", plate_number="BBB2",
                               capacity_tonnes=20)
        get = lambda q: [v["plate_number"] for v in self._list(q)]
        self.assertEqual(sorted(get("search=tendai")), ["AAA1", "BBB2"])
        self.assertEqual(get("truck_type=tipper"), ["AAA1"])
        self.assertEqual(get("is_active=true"), ["BBB2"])

    def _list(self, q):
        d = self.api.get("/api/vehicles/?" + q).data
        return d["results"] if isinstance(d, dict) else d
