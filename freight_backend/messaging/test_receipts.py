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
class ChatTicksTests(TransactionTestCase):
    """Sent (✓) -> delivered (✓✓) -> read (✓✓ highlighted), as the app shows."""

    def setUp(self):
        self.alice = User.objects.create_user(username="alice", password="x")
        self.bob = User.objects.create_user(username="bob", password="x")
        self.room = ChatRoom.objects.create(name="Load chat")
        self.room.member.set([self.alice, self.bob])

    def _socket(self, user):
        token = str(AccessToken.for_user(user))
        return WebsocketCommunicator(application, f"/ws/users/{user.id}/chat/?token={token}")

    async def _next(self, ws, action):
        """Next message of a given action (skips online-user lists)."""
        for _ in range(10):
            m = await ws.receive_json_from(timeout=2)
            if m.get("action") == action:
                return m
        raise AssertionError(f"no {action}")

    def test_sent_delivered_read_while_both_online(self, _notify):
        async_to_sync(self._both_online)()

    async def _both_online(self):
        alice, bob = self._socket(self.alice), self._socket(self.bob)
        self.assertTrue((await alice.connect())[0])
        self.assertTrue((await bob.connect())[0])

        await alice.send_json_to({
            "action": "message", "roomId": self.room.roomId,
            "message": "Hi Bob", "clientMessageId": "c-1",
        })
        sent = await self._next(alice, "sent")
        self.assertEqual(sent["id"], "c-1")  # same id the app already shows

        got = await self._next(bob, "message")
        self.assertEqual(got["id"], "c-1")
        self.assertEqual(got["username"], "alice")

        # Bob's app has it -> Alice sees two ticks.
        await bob.send_json_to({"action": "delivered", "roomId": self.room.roomId, "keys": ["c-1"]})
        delivered = await self._next(alice, "receipt")
        self.assertEqual((delivered["status"], delivered["keys"]), ("delivered", ["c-1"]))

        # Bob opens the chat -> read.
        await bob.send_json_to({"action": "read", "roomId": self.room.roomId})
        read = await self._next(alice, "receipt")
        self.assertEqual((read["status"], read["keys"]), ("read", ["c-1"]))

        msg = await ChatMessage.objects.aget(client_id="c-1")
        self.assertIsNotNone(msg.delivered_at)
        self.assertIsNotNone(msg.read_at)
        await alice.disconnect()
        await bob.disconnect()

    def test_delivered_when_recipient_comes_online(self, _notify):
        async_to_sync(self._comes_online)()

    async def _comes_online(self):
        alice = self._socket(self.alice)
        await alice.connect()
        await alice.send_json_to({
            "action": "message", "roomId": self.room.roomId,
            "message": "You there?", "clientMessageId": "c-2",
        })
        await self._next(alice, "sent")

        # Bob was offline; as soon as his app connects it's delivered.
        bob = self._socket(self.bob)
        await bob.connect()
        receipt = await self._next(alice, "receipt")
        self.assertEqual((receipt["status"], receipt["keys"]), ("delivered", ["c-2"]))
        await alice.disconnect()
        await bob.disconnect()

    def test_own_messages_are_never_marked_by_sender(self, _notify):
        async_to_sync(self._own_messages)()

    async def _own_messages(self):
        alice = self._socket(self.alice)
        await alice.connect()
        await alice.send_json_to({
            "action": "message", "roomId": self.room.roomId,
            "message": "note", "clientMessageId": "c-3",
        })
        await self._next(alice, "sent")
        await alice.send_json_to({"action": "read", "roomId": self.room.roomId})
        self.assertTrue(await alice.receive_nothing(timeout=0.5))
        msg = await ChatMessage.objects.aget(client_id="c-3")
        self.assertIsNone(msg.read_at)
        await alice.disconnect()

    def test_history_has_ticks_and_is_members_only(self, _notify):
        ChatMessage.objects.create(
            chat=self.room, user=self.alice, message="hello", client_id="c-4"
        )
        api = APIClient()
        api.force_authenticate(self.alice)
        res = api.get(f"/api/messaging/chats/{self.room.roomId}/messages")
        rows = res.data["results"] if isinstance(res.data, dict) else res.data
        self.assertEqual(rows[0]["key"], "c-4")
        self.assertIn("read_at", rows[0])

        outsider = User.objects.create_user(username="eve", password="x")
        api.force_authenticate(outsider)
        res = api.get(f"/api/messaging/chats/{self.room.roomId}/messages")
        rows = res.data["results"] if isinstance(res.data, dict) else res.data
        self.assertEqual(len(rows), 0)
