import io
import json
import shutil
import tempfile
from datetime import date
from unittest import mock

from django.contrib.auth import get_user_model
from django.core.files.uploadedfile import SimpleUploadedFile
from django.core import mail
from django.core.cache import cache
from django.test import override_settings
from PIL import Image
from rest_framework.test import APITestCase

from marketplace import views as market_views
from marketplace.models import Vehicle
from verification import rules
from verification.models import Verification

User = get_user_model()
TMP = tempfile.mkdtemp()


def photo(name="p.jpg"):
    buf = io.BytesIO()
    Image.new("RGB", (8, 8), "red").save(buf, "JPEG")
    return SimpleUploadedFile(name, buf.getvalue(), content_type="image/jpeg")


class InlineThread:
    def __init__(self, target):
        self.start = target


DETAILS = {
    "first_name": "Rudo", "last_name": "Moyo", "phone": "+263771234567",
    "national_id_number": "63-123456-A-12", "date_of_birth": "1990-04-02",
    "home_address": "12 Samora Rd", "city": "Harare", "country": "Zimbabwe",
    "next_of_kin_name": "Tendai Moyo", "next_of_kin_relationship": "Brother",
    "next_of_kin_phone": "+263772222222",
}


@override_settings(PRIVATE_MEDIA_ROOT=TMP, REQUIRE_VERIFICATION=True)
class VerificationBase(APITestCase):
    @classmethod
    def tearDownClass(cls):
        super().tearDownClass()
        shutil.rmtree(TMP, ignore_errors=True)

    def setUp(self):
        cache.clear()  # the request limit counts across tests
        self.addCleanup(cache.clear)
        self.driver = User.objects.create_user(username="drv", password="x12345", role="driver")
        self.shipper = User.objects.create_user(username="shp", password="x12345", role="shipper")
        self.admin = User.objects.create_user(username="adm", password="x12345", role="admin")
        # Emails go out on a thread; send them straight away in tests.
        patcher = mock.patch("config.emails.threading", mock.Mock(Thread=InlineThread))
        patcher.start()
        self.addCleanup(patcher.stop)
        User.objects.filter(pk=self.driver.pk).update(email="drv@example.com")
        self.driver.refresh_from_db()
        self.other = User.objects.create_user(username="oth", password="x12345", role="driver")

    def fill_driver(self):
        self.client.force_authenticate(self.driver)
        body = dict(DETAILS, license_number="L123", license_class="EC",
                    license_expiry=str(date(2030, 1, 1)))
        self.assertEqual(self.client.patch("/api/verification/", body, format="json").status_code, 200)
        for kind in rules.DRIVER_PHOTOS:
            r = self.client.post("/api/verification/photos/", {"kind": kind, "image": photo()})
            self.assertEqual(r.status_code, 201, r.content)
        truck = Vehicle.objects.create(owner=self.driver, truck_type=Vehicle._meta.get_field(
            "truck_type").choices[0][0], plate_number="ABC123", capacity_tonnes=10)
        for kind in rules.VEHICLE_PHOTOS:
            r = self.client.post(f"/api/verification/vehicles/{truck.id}/photos/",
                                 {"kind": kind, "image": photo()})
            self.assertEqual(r.status_code, 201, r.content)
        return truck


class VerificationFlowTests(VerificationBase):
    def test_cannot_submit_until_complete(self):
        self.client.force_authenticate(self.driver)
        res = self.client.get("/api/verification/")
        self.assertEqual(res.data["status"], "not_submitted")
        self.assertFalse(res.data["can_submit"])
        self.assertIn("Next of kin: name", res.data["missing"])
        self.assertIn("At least one truck", res.data["missing"])
        self.assertEqual(self.client.post("/api/verification/submit/").status_code, 400)

    def test_full_driver_flow_approve(self):
        self.fill_driver()
        res = self.client.get("/api/verification/")
        self.assertEqual(res.data["missing"], [])
        self.assertEqual(self.client.post("/api/verification/submit/").data["status"], "pending")
        # Locked while waiting for review.
        self.assertEqual(self.client.patch("/api/verification/", {"city": "Bulawayo"},
                                           format="json").status_code, 409)

        self.client.force_authenticate(self.admin)
        queue = self.client.get("/api/admin/verifications/")
        self.assertEqual([r["user_id"] for r in queue.data["results"]], [self.driver.id])
        self.assertEqual(queue.data["counts"]["pending"], 1)
        detail = self.client.get(f"/api/admin/verifications/{self.driver.id}/").data
        self.assertEqual(detail["details"]["next_of_kin_name"], "Tendai Moyo")
        self.assertEqual(len(detail["vehicles"][0]["photos"]), len(rules.VEHICLE_PHOTOS))
        # Admin can open the private photos.
        url = detail["photos"]["face_left"]["url"]
        self.assertEqual(self.client.get(url).status_code, 200)

        self.client.post(f"/api/admin/verifications/{self.driver.id}/approve/")
        self.driver.refresh_from_db()
        self.assertTrue(self.driver.is_verified)
        self.assertEqual([m.to for m in mail.outbox], [["drv@example.com"]] * 2)
        self.assertEqual([m.subject for m in mail.outbox], [
            "We received your details", "Your innTruck account is approved"])
        self.assertEqual(Verification.objects.get(user=self.driver).status, "approved")

    def test_reject_needs_reason_and_reopens_editing(self):
        self.fill_driver()
        self.client.post("/api/verification/submit/")
        self.client.force_authenticate(self.admin)
        url = f"/api/admin/verifications/{self.driver.id}/reject/"
        self.assertEqual(self.client.post(url, {}, format="json").status_code, 400)
        self.client.post(url, {"reason": "Face photo is blurry"}, format="json")
        self.client.force_authenticate(self.driver)
        res = self.client.get("/api/verification/")
        self.assertEqual(res.data["status"], "rejected")
        self.assertEqual(res.data["rejection_reason"], "Face photo is blurry")
        self.assertIn("Face photo is blurry", mail.outbox[-1].body)
        self.assertTrue(res.data["can_submit"])
        self.assertEqual(self.client.patch("/api/verification/", {"city": "Gweru"},
                                           format="json").status_code, 200)

    def test_removed_approval_can_be_sent_again(self):
        Verification.objects.create(user=self.driver, status="approved")
        self.client.force_authenticate(self.driver)
        self.assertEqual(self.client.get("/api/verification/").data["status"], "rejected")

    def test_photos_are_private(self):
        self.client.force_authenticate(self.driver)
        self.client.post("/api/verification/photos/", {"kind": "face_front", "image": photo()})
        url = self.client.get("/api/verification/").data["photos"]["face_front"]["url"]
        self.assertEqual(self.client.get(url).status_code, 200)
        self.client.force_authenticate(self.other)
        self.assertEqual(self.client.get(url).status_code, 404)
        self.client.force_authenticate(None)
        self.assertEqual(self.client.get(url).status_code, 401)

    def test_rejects_non_image(self):
        self.client.force_authenticate(self.driver)
        bad = SimpleUploadedFile("x.jpg", b"not an image", content_type="image/jpeg")
        r = self.client.post("/api/verification/photos/", {"kind": "face_front", "image": bad})
        self.assertEqual(r.status_code, 400)

    def test_cannot_upload_to_someone_elses_truck(self):
        truck = Vehicle.objects.create(owner=self.other, truck_type=Vehicle._meta.get_field(
            "truck_type").choices[0][0], plate_number="ZZZ999", capacity_tonnes=5)
        self.client.force_authenticate(self.driver)
        r = self.client.post(f"/api/verification/vehicles/{truck.id}/photos/",
                             {"kind": "front", "image": photo()})
        self.assertEqual(r.status_code, 404)

    def test_non_admin_cannot_review(self):
        self.client.force_authenticate(self.driver)
        self.assertEqual(self.client.get("/api/admin/verifications/").status_code, 403)
        self.assertEqual(self.client.post(
            f"/api/admin/verifications/{self.driver.id}/approve/").status_code, 403)

    def test_shipper_needs_only_personal_details(self):
        self.client.force_authenticate(self.shipper)
        self.client.patch("/api/verification/", DETAILS, format="json")
        for kind in rules.SHIPPER_PHOTOS:
            self.client.post("/api/verification/photos/", {"kind": kind, "image": photo()})
        res = self.client.get("/api/verification/")
        self.assertEqual(res.data["missing"], [])
        self.assertFalse(res.data["needs_vehicle"])

    def test_unverified_blocked_from_posting_and_bidding(self):
        self.client.force_authenticate(self.shipper)
        r = self.client.post("/api/loads/", {"title": "x"}, format="json")
        self.assertEqual(r.status_code, 403)
        self.assertEqual(r.data["code"], "verification_required")
        self.client.force_authenticate(self.driver)
        r = self.client.post("/api/bids/", {"load": 1, "price": "10"}, format="json")
        self.assertEqual(r.status_code, 403)
        self.assertEqual(r.data["code"], "verification_required")

    def test_unverified_driver_hidden_from_shippers(self):
        market_views._DRIVER_PRESENCE.clear()
        self.addCleanup(market_views._DRIVER_PRESENCE.clear)
        self.client.force_authenticate(self.driver)
        self.client.post("/api/presence/update/",
                         {"lat": -17.83, "lng": 31.05, "is_online": True}, format="json")
        self.client.force_authenticate(self.shipper)
        q = "/api/presence/nearby/?lat=-17.83&lng=31.05&radius_km=10"
        self.assertEqual(self.client.get(q).data["results"], [])
        User.objects.filter(pk=self.driver.pk).update(is_verified=True)
        self.assertEqual(len(self.client.get(q).data["results"]), 1)

class SignUpTests(APITestCase):
    def test_null_fields_do_not_block_sign_up(self):
        for role in ("driver", "shipper"):
            with mock.patch("accounts.views.send_otp_verification"):
                r = self.client.post("/api/auth/register/", {
                    "username": role, "email": f"{role}@example.com", "password": "secret123",
                    "first_name": "A", "last_name": "B", "role": role, "phone": "",
                    "company_name": "", "national_id_number": None,
                    "license_number": None, "license_expiry": None,
                }, format="json")
            self.assertEqual(r.status_code, 201, r.content)


@override_settings(PRIVATE_MEDIA_ROOT=TMP, GEMINI_API_KEY="k", GEMINI_MODELS=["a", "b"])
class AiCheckTests(VerificationBase):
    """Gemini itself is replaced."""

    def reply(self, **read):
        from verification import ai_check
        data = {
            "summary": "All fine.",
            "checks": [{"key": k, "status": "pass", "note": "ok"} for k in ai_check.CHECKS],
            "read": dict({"id_name": "MOYO RUDO", "id_number": "63 123456 A12",
                          "id_date_of_birth": "1990-04-02", "license_name": "Rudo Moyo",
                          "license_number": "L-123", "license_expiry": "2030-01-01"}, **read),
            "plates": [{"truck": 1, "plate": "abc 123"}],
        }
        return {"candidates": [{"content": {"parts": [{"text": json.dumps(data)}]}}]}

    def check(self, **kw):
        with mock.patch("verification.ai_check._post", **kw) as post:
            res = self.client.post(f"/api/admin/verifications/{self.driver.id}/ai-check/")
        return res, post

    def test_clear_pass_approves(self):
        self.fill_driver()
        self.client.post("/api/verification/submit/")
        self.client.force_authenticate(self.admin)
        res, post = self.check(return_value=self.reply())
        self.assertEqual(res.status_code, 200, res.content)
        self.assertEqual(res.data["ai_check"]["overall"], "good", res.data["ai_check"])
        self.assertEqual(res.data["status"], "approved")
        self.assertTrue(User.objects.get(pk=self.driver.pk).is_verified)
        self.assertIn("Approved automatically", res.data["admin_notes"])
        self.assertIn("approved", mail.outbox[-1].subject)
        # Nothing the person typed goes to Google.
        body = post.call_args[0][1].decode()
        for secret in ("Moyo", "63-123456", "+263771234567", "ABC123", "1990-04-02"):
            self.assertNotIn(secret, body)
        # The person never sees it.
        self.client.force_authenticate(self.driver)
        self.assertNotIn("ai_check", self.client.get("/api/verification/").data)

    def test_correcting_a_detail_approves_at_once(self):
        self.fill_driver()
        self.client.post("/api/verification/submit/")
        self.client.force_authenticate(self.admin)
        url = f"/api/admin/verifications/{self.driver.id}/"
        res, _ = self.check(return_value=self.reply(id_date_of_birth="1991-05-06"))
        self.assertEqual(res.data["ai_check"]["overall"], "look")
        self.assertEqual(res.data["status"], "pending")
        # Notes alone never approve.
        self.assertEqual(self.client.patch(url, {"admin_notes": "DOB typo"}, format="json").data["status"], "pending")
        res = self.client.patch(url, {"date_of_birth": "1991-05-06"}, format="json")
        self.assertEqual(res.status_code, 200, res.content)
        self.assertEqual(res.data["ai_check"]["overall"], "good")
        self.assertEqual(res.data["status"], "approved")
        self.assertTrue(User.objects.get(pk=self.driver.pk).is_verified)
        self.assertIn("approved", mail.outbox[-1].subject)

    def test_rejected_over_a_detail_is_approved_once_corrected(self):
        self.fill_driver()
        self.client.post("/api/verification/submit/")
        self.client.force_authenticate(self.admin)
        url = f"/api/admin/verifications/{self.driver.id}/"
        self.check(return_value=self.reply(id_date_of_birth="1991-05-06"))
        self.client.post(f"{url}reject/", {"reason": "Date of birth doesn't match"}, format="json")
        self.assertEqual(self.client.get(url).data["status"], "rejected")
        res = self.client.patch(url, {"date_of_birth": "1991-05-06"}, format="json")
        self.assertEqual(res.data["status"], "approved")
        self.assertEqual(res.data["rejection_reason"], "")

    def test_waiting_pass_is_approved_when_opened(self):
        # A pass saved before an earlier fix (e.g. switched off at the time).
        self.fill_driver()
        self.client.post("/api/verification/submit/")
        self.client.force_authenticate(self.admin)
        with override_settings(AI_AUTO_APPROVE=False):
            self.assertEqual(self.check(return_value=self.reply())[0].data["status"], "pending")
        rec = self.client.get(f"/api/admin/verifications/{self.driver.id}/").data
        self.assertEqual(rec["status"], "approved")

    def test_id_numbers_are_written_one_way(self):
        from accounts.id_numbers import tidy_id_number
        for typed in ("58-2007337 V 67 CIT M", "582007337v67", "58 2007337 V 67", "58-2007337V67"):
            self.assertEqual(tidy_id_number(typed), "58-2007337V67", typed)
        for other in ("FN123456", "8001015009087", ""):
            self.assertEqual(tidy_id_number(other), other)
        self.client.force_authenticate(self.driver)
        res = self.client.patch("/api/verification/", {"national_id_number": "58 2007337 v 67"}, format="json")
        self.assertEqual(res.status_code, 200, res.content)
        self.assertEqual(User.objects.get(pk=self.driver.pk).national_id_number, "58-2007337V67")
        self.client.force_authenticate(self.admin)
        res = self.client.patch(f"/api/admin/verifications/{self.driver.id}/",
                                {"national_id_number": "58-2007337 V 67 CIT M"}, format="json")
        self.assertEqual(res.data["details"]["national_id_number"], "58-2007337V67")
        # Either way of writing it matches what the card shows.
        from verification.ai_check import _same_number
        self.assertTrue(_same_number("58-2007337V67", "58-2007337 V 67 CIT M"))

    def test_number_with_extra_print_still_matches(self):
        from verification.ai_check import _same_number
        self.assertTrue(_same_number("582007337V67", "58-2007337 V 67 CIT M"))
        self.assertFalse(_same_number("582007337V67", "58-2007337 V 61"))
        self.assertFalse(_same_number("", "58"))

    @override_settings(AI_AUTO_APPROVE=False)
    def test_auto_approve_can_be_switched_off(self):
        self.fill_driver()
        self.client.post("/api/verification/submit/")
        self.client.force_authenticate(self.admin)
        res, _ = self.check(return_value=self.reply())
        self.assertEqual(res.data["status"], "pending")

    def test_mismatch_and_stale(self):
        truck = self.fill_driver()
        self.client.force_authenticate(self.admin)
        res, _ = self.check(return_value=self.reply(id_number="63-999999-A-12"))
        self.assertEqual(res.data["ai_check"]["overall"], "look")
        row = [c for c in res.data["ai_check"]["compared"] if c["label"] == "ID number"][0]
        self.assertIs(row["match"], False)
        self.client.force_authenticate(self.driver)
        self.client.post(f"/api/verification/vehicles/{truck.id}/photos/", {"kind": "front", "image": photo()})
        self.client.force_authenticate(self.admin)
        rec = self.client.get(f"/api/admin/verifications/{self.driver.id}/").data
        self.assertTrue(rec["ai_check"]["stale"])

    def test_falls_back_to_next_model_then_gives_up(self):
        import urllib.error
        busy = lambda: urllib.error.HTTPError("u", 503, "busy", {}, io.BytesIO(b"busy"))
        self.fill_driver()
        self.client.force_authenticate(self.admin)
        res, post = self.check(side_effect=[busy(), self.reply()])
        self.assertEqual(res.data["ai_check"]["model"], "b")
        res, _ = self.check(side_effect=[busy(), busy()])
        self.assertEqual(res.status_code, 503)
        with override_settings(GEMINI_API_KEY=""):
            res, post = self.check(return_value=self.reply())
        self.assertEqual(res.status_code, 503)
        post.assert_not_called()

    def test_only_admins(self):
        self.client.force_authenticate(self.driver)
        res, post = self.check(return_value=self.reply())
        self.assertEqual(res.status_code, 403)
        post.assert_not_called()


@override_settings(PRIVATE_MEDIA_ROOT=TMP, GEMINI_API_KEY="k", GEMINI_MODELS=["a"])
class AutoCheckTests(VerificationBase):
    """Shippers are checked as soon as they submit; drivers are not."""

    def reply(self, **read):
        from verification import ai_check
        data = {
            "summary": "ok",
            "checks": [{"key": k, "status": "pass", "note": "ok"} for k in ai_check.CHECKS],
            "read": dict({"id_name": "Rudo Moyo", "id_number": "63-123456-A-12",
                          "id_date_of_birth": "1990-04-02"}, **read),
        }
        return {"candidates": [{"content": {"parts": [{"text": json.dumps(data)}]}}]}

    def submit(self, post):
        class Inline:
            def __init__(self, target, args=(), daemon=None):
                self.start = lambda: target(*args)
        with mock.patch("verification.ai_check._post", post), \
                mock.patch("verification.ai_check.connection"), \
                mock.patch("verification.ai_check.time.sleep"), \
                mock.patch("verification.ai_check.threading", mock.Mock(Thread=Inline)), \
                self.captureOnCommitCallbacks(execute=True):
            res = self.client.post("/api/verification/submit/")
        self.assertEqual(res.status_code, 200, res.content)
        return res

    def fill_shipper(self):
        User.objects.filter(pk=self.shipper.pk).update(email="shp@example.com")
        self.shipper.refresh_from_db()
        self.client.force_authenticate(self.shipper)
        self.client.patch("/api/verification/", DETAILS, format="json")
        for kind in rules.SHIPPER_PHOTOS:
            self.client.post("/api/verification/photos/", {"kind": kind, "image": photo()})

    def test_good_documents(self):
        self.fill_shipper()
        res = self.submit(mock.Mock(return_value=self.reply()))
        self.assertEqual(res.data["ai_feedback"]["state"], "checking")
        self.client.force_authenticate(User.objects.get(pk=self.shipper.pk))  # as the next request would
        rec = self.client.get("/api/verification/").data
        self.assertEqual(rec["status"], "approved")  # a clear pass approves at once
        self.assertTrue(User.objects.get(pk=self.shipper.pk).is_verified)
        self.assertEqual(mail.outbox[-1].to, ["shp@example.com"])
        self.assertIn("approved", mail.outbox[-1].subject)
        self.assertEqual(self.client.post("/api/verification/fix/").status_code, 409)

    def test_problem_can_be_fixed_and_sent_again(self):
        self.fill_shipper()
        self.submit(mock.Mock(return_value=self.reply(id_number="11-111111-B-11")))
        rec = self.client.get("/api/verification/").data
        self.assertEqual(rec["ai_feedback"]["state"], "issues")
        self.assertIn("ID number", rec["ai_feedback"]["items"][0])
        self.assertIn("ID number", mail.outbox[-1].body)
        res = self.client.post("/api/verification/fix/")
        self.assertEqual(res.status_code, 200)
        self.assertEqual(res.data["status"], "rejected")
        self.assertTrue(res.data["can_submit"])
        self.submit(mock.Mock(return_value=self.reply()))  # fixed: now a clear pass
        self.client.force_authenticate(User.objects.get(pk=self.shipper.pk))
        self.assertEqual(self.client.get("/api/verification/").data["status"], "approved")

    def test_ai_down_changes_nothing(self):
        self.fill_shipper()
        post = mock.Mock(side_effect=OSError("down"))
        self.submit(post)
        self.assertEqual(post.call_count, 3)
        self.assertEqual(self.client.get("/api/verification/").data["status"], "pending")

    def test_drivers_are_not_checked(self):
        self.fill_driver()
        post = mock.Mock(return_value=self.reply())
        res = self.submit(post)
        post.assert_not_called()
        self.assertIsNone(res.data["ai_feedback"])


@override_settings(PRIVATE_MEDIA_ROOT=TMP)
class AdminCorrectionTests(VerificationBase):
    def test_admin_corrects_details_and_comparison_follows(self):
        self.fill_driver()
        self.client.post("/api/verification/submit/")
        v = Verification.objects.get(user=self.driver)
        v.admin_notes = "keep me"
        v.ai_check = {"overall": "look", "summary": "", "checks": [], "compared": [], "model": "a",
                      "read": {"id_name": "Rudo Moyo", "id_number": "63-123456-A-12",
                               "id_date_of_birth": "1991-05-06", "license_name": "", "license_number": "",
                               "license_expiry": ""}, "plates": {}}
        from django.utils import timezone
        v.ai_checked_at = timezone.now()
        v.save()
        self.client.force_authenticate(self.admin)
        url = f"/api/admin/verifications/{self.driver.id}/"
        row = lambda d: [c for c in d["ai_check"]["compared"] if c["label"] == "Date of birth"][0]
        self.assertIs(row(self.client.get(url).data)["match"], False)
        res = self.client.patch(url, {"date_of_birth": "1991-05-06", "next_of_kin_name": "Chipo Moyo",
                                      "license_class": "4"}, format="json")
        self.assertEqual(res.status_code, 200, res.content)
        self.assertIs(row(res.data)["match"], True)
        self.assertEqual(res.data["details"]["next_of_kin_name"], "Chipo Moyo")
        self.assertEqual(res.data["admin_notes"], "keep me")  # notes untouched when not sent
        self.assertEqual(res.data["status"], "pending")
        self.assertEqual(self.client.patch(url, {"date_of_birth": "not a date"}, format="json").status_code, 400)
