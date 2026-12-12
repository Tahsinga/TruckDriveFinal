import json

from channels.db import database_sync_to_async
from channels.testing import WebsocketCommunicator
from django.contrib.auth import get_user_model
from django.test import TransactionTestCase, TestCase
from rest_framework.test import APIClient

from calling.models import CallSession
from messaging.consumers import ChatConsumer
from messaging.models import ChatMessage, ChatRoom

User = get_user_model()


class ChatConsumerTests(TransactionTestCase):
    """The chat socket the app uses: ws/users/<id>/chat/."""

    def setUp(self):
        self.user1 = User.objects.create_user(username="sender", password="pass")
        self.user2 = User.objects.create_user(username="receiver", password="pass")
        self.room = ChatRoom.objects.create(type="DM", name="Direct Chat")
        self.room.member.set([self.user1, self.user2])

    async def connect(self, user, route_id=None):
        path = f"/ws/users/{route_id or user.id}/chat/"
        communicator = WebsocketCommunicator(ChatConsumer.as_asgi(), path)
        communicator.scope["user"] = user
        communicator.scope["url_route"] = {"kwargs": {"userId": str(route_id or user.id)}}
        connected, _ = await communicator.connect()
        return communicator, connected

    async def next_frame(self, communicator, action):
        """The next frame with this action, skipping who-is-online updates."""
        while True:
            frame = json.loads(await communicator.receive_from(timeout=3))
            if frame.get("action") == action:
                return frame

    async def test_message_reaches_the_other_person(self):
        sender, ok1 = await self.connect(self.user1)
        receiver, ok2 = await self.connect(self.user2)
        self.assertTrue(ok1 and ok2)

        await sender.send_to(text_data=json.dumps({
            "action": "message", "roomId": self.room.roomId,
            "message": "Hello world", "clientMessageId": "c-1",
        }))
        sent = await self.next_frame(sender, "sent")  # single tick
        got = await self.next_frame(receiver, "message")

        self.assertEqual(sent["clientMessageId"], "c-1")
        self.assertEqual(got["message"], "Hello world")
        self.assertEqual(got["user"], self.user1.id)
        self.assertEqual(got["id"], sent["id"])
        saved = await database_sync_to_async(ChatMessage.objects.get)()
        self.assertEqual((saved.message, saved.user_id), ("Hello world", self.user1.id))

        await sender.disconnect()
        await receiver.disconnect()

    async def test_read_receipt_reaches_the_sender(self):
        sender, _ = await self.connect(self.user1)
        receiver, _ = await self.connect(self.user2)
        await sender.send_to(text_data=json.dumps({
            "action": "message", "roomId": self.room.roomId,
            "message": "Please read this", "clientMessageId": "c-2",
        }))
        sent = await self.next_frame(sender, "sent")
        await self.next_frame(receiver, "message")

        await receiver.send_to(text_data=json.dumps({"action": "read", "roomId": self.room.roomId}))
        receipt = await self.next_frame(sender, "receipt")  # ticks turn blue

        self.assertEqual(receipt["status"], "read")
        self.assertEqual(receipt["keys"], [sent["id"]])
        self.assertEqual(receipt["by"], self.user2.id)
        saved = await database_sync_to_async(ChatMessage.objects.get)()
        self.assertIsNotNone(saved.read_at)

        await sender.disconnect()
        await receiver.disconnect()

    async def test_cannot_connect_as_someone_else(self):
        _, connected = await self.connect(self.user1, route_id=self.user2.id)
        self.assertFalse(connected)

    async def test_cannot_post_into_someone_elses_chat(self):
        outsider = await database_sync_to_async(User.objects.create_user)(username="outsider", password="pass")
        communicator, connected = await self.connect(outsider)
        self.assertTrue(connected)
        await communicator.send_to(text_data=json.dumps({
            "action": "message", "roomId": self.room.roomId, "message": "let me in",
        }))
        await communicator.receive_nothing(timeout=0.5)  # time for it to be (not) saved
        count = await database_sync_to_async(ChatMessage.objects.count)()
        self.assertEqual(count, 0)
        await communicator.disconnect()


class ContactsApiTests(TestCase):
    def setUp(self):
        self.client = APIClient()
        self.user1 = User.objects.create_user(username="sender", password="pass")
        self.user2 = User.objects.create_user(username="receiver", password="pass")
        self.user3 = User.objects.create_user(username="caller", password="pass")

        self.chat_room = ChatRoom.objects.create(type="DM", name="Direct Chat")
        self.chat_room.member.set([self.user1, self.user2])

        self.call_session = CallSession.objects.create(caller=self.user1, callee=self.user3)

    def test_contacts_endpoint_returns_unique_contacts(self):
        self.client.force_authenticate(user=self.user1)

        response = self.client.get(f"/api/users/{self.user1.id}/contacts")

        self.assertEqual(response.status_code, 200)
        self.assertEqual(len(response.data), 2)
        returned_ids = [item["user"]["id"] for item in response.data]
        self.assertCountEqual(returned_ids, [self.user2.id, self.user3.id])

    def test_contacts_endpoint_blocks_other_users(self):
        self.client.force_authenticate(user=self.user2)

        response = self.client.get(f"/api/users/{self.user1.id}/contacts")

        self.assertEqual(response.status_code, 403)
