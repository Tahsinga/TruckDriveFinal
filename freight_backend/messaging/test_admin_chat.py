from unittest import mock

from asgiref.sync import async_to_sync
from channels.testing import WebsocketCommunicator
from django.contrib.auth import get_user_model
from django.test import TransactionTestCase
from rest_framework.test import APIClient
from rest_framework_simplejwt.tokens import AccessToken

from config.asgi import application
from messaging.models import ChatMessage, ChatRoom

User = get_user_model()


@mock.patch("messaging.services.send_user_notification")
class AdminChatTests(TransactionTestCase):
    """Admin dashboard messaging drivers/shippers: important flag, live
    delivery to an open app, unread counts and read ticks."""

    def setUp(self):
        self.admin = User.objects.create_superuser("boss", password="x")
        self.driver = User.objects.create_user("drv", password="x", role="driver")
        self.shipper = User.objects.create_user("shp", password="x", role="shipper")
        self.api = APIClient()
        self.api.force_authenticate(self.admin)

    def _start(self, user):
        return self.api.post("/api/messaging/admin/chats", {"user_id": user.id}, format="json")

    def test_only_admins_can_start_chats(self, _notify):
        c = APIClient()
        c.force_authenticate(self.shipper)
        res = c.post("/api/messaging/admin/chats", {"user_id": self.driver.id}, format="json")
        self.assertEqual(res.status_code, 403)

    def test_start_reuses_the_same_room(self, _notify):
        first = self._start(self.driver)
        second = self._start(self.driver)
        self.assertEqual(first.status_code, 201)
        self.assertEqual(second.status_code, 200)
        self.assertEqual(first.data["room_id"], second.data["room_id"])
        self.assertEqual(self._start(self.shipper).status_code, 201)
        self.assertEqual(ChatRoom.objects.filter(type="ADMIN").count(), 2)

    def test_admin_message_is_important_and_notifies(self, notify):
        room_id = self._start(self.driver).data["room_id"]
        res = self.api.post(f"/api/messaging/chats/{room_id}/send", {"message": "Call the office"}, format="json")
        self.assertEqual(res.status_code, 201)
        self.assertTrue(res.data["is_important"])
        kwargs = notify.call_args.kwargs
        self.assertEqual(kwargs["user"], self.driver)
        self.assertTrue(kwargs["data"]["important"])
        self.assertIn("Important", kwargs["title"])

    def test_driver_reply_is_not_important_and_counts_unread(self, _notify):
        room_id = self._start(self.driver).data["room_id"]
        drv = APIClient()
        drv.force_authenticate(self.driver)
        drv.post(f"/api/messaging/chats/{room_id}/send", {"message": "ok"}, format="json")
        self.assertFalse(ChatMessage.objects.get(message="ok").is_important)

        chats = self.api.get("/api/messaging/admin/chats").data
        self.assertEqual(chats[0]["unread"], 1)
        self.assertEqual(chats[0]["others"][0]["id"], self.driver.id)

        self.assertEqual(self.api.post(f"/api/messaging/chats/{room_id}/read").status_code, 200)
        self.assertEqual(self.api.get("/api/messaging/admin/chats").data[0]["unread"], 0)
        self.assertIsNotNone(ChatMessage.objects.get(message="ok").read_at)

    def test_support_chat_is_shared_by_all_admins(self, _notify):
        room_id = self._start(self.driver).data["room_id"]
        other = User.objects.create_superuser("boss2", password="x")
        c = APIClient()
        c.force_authenticate(other)
        # The second admin sees the driver's Support chat and can reply in it.
        chats = c.get("/api/messaging/admin/chats").data
        self.assertEqual([x["room_id"] for x in chats], [room_id])
        self.assertEqual([o["id"] for o in chats[0]["others"]], [self.driver.id])
        self.assertEqual(c.post(f"/api/messaging/chats/{room_id}/send", {"message": "hi"},
                                format="json").status_code, 201)
        self.assertEqual(c.post("/api/messaging/admin/chats", {"user_id": self.driver.id},
                                format="json").data["room_id"], room_id)
        self.assertEqual(ChatRoom.objects.get(roomId=room_id).name, "TruckRequest Support")

    @mock.patch("notifications.utils.send_push_to_users")
    def test_announcement_lands_in_support_chat(self, _push, notify):
        room_id = self._start(self.driver).data["room_id"]
        res = self.api.post("/api/admin/announcements/", {
            "title": "Fuel strike", "message": "Expect delays.", "audience": "everyone"}, format="json")
        self.assertEqual(res.status_code, 201)
        msg = ChatMessage.objects.get(chat__roomId=room_id)
        self.assertEqual(msg.message, "\U0001F4E3 Fuel strike\n\nExpect delays.")
        self.assertTrue(msg.is_important)
        # The shipper had no Support chat yet; one is made for them.
        self.assertTrue(ChatRoom.objects.filter(type="ADMIN", member=self.shipper).exists())
        notify.assert_not_called()          # the announcement's own push is enough

    def test_non_member_cannot_send(self, _notify):
        room_id = self._start(self.driver).data["room_id"]
        c = APIClient()
        c.force_authenticate(self.shipper)
        res = c.post(f"/api/messaging/chats/{room_id}/send", {"message": "hi"}, format="json")
        self.assertEqual(res.status_code, 404)

    def test_open_app_gets_new_room_and_message_live(self, _notify):
        async_to_sync(self._live)()

    async def _next(self, ws, action):
        for _ in range(10):
            m = await ws.receive_json_from(timeout=2)
            if m.get("action") == action:
                return m
        raise AssertionError(f"no {action}")

    async def _live(self):
        from channels.db import database_sync_to_async

        token = str(AccessToken.for_user(self.driver))
        ws = WebsocketCommunicator(application, f"/ws/users/{self.driver.id}/chat/?token={token}")
        connected, _ = await ws.connect()
        self.assertTrue(connected)

        # The driver's app is open; the admin starts a brand-new chat.
        res = await database_sync_to_async(self._start)(self.driver)
        room_id = res.data["room_id"]
        added = await self._next(ws, "room_added")
        self.assertEqual(added["roomId"], room_id)

        await database_sync_to_async(self.api.post)(
            f"/api/messaging/chats/{room_id}/send", {"message": "Urgent"}, format="json"
        )
        msg = await self._next(ws, "message")
        self.assertEqual(msg["message"], "Urgent")
        self.assertTrue(msg["important"])
        await ws.disconnect()
