import json

from channels.testing import WebsocketCommunicator
from django.contrib.auth import get_user_model
from django.test import TransactionTestCase, TestCase
from rest_framework.test import APIClient

from calling.models import CallSession
from messaging.consumers import ChatConsumer
from messaging.models import ChatRoom, Conversation

User = get_user_model()


class ChatConsumerTests(TransactionTestCase):
    def setUp(self):
        self.user1 = User.objects.create_user(username="sender", password="pass")
        self.user2 = User.objects.create_user(username="receiver", password="pass")
        self.conversation = Conversation.objects.create()
        self.conversation.participants.set([self.user1, self.user2])

    async def test_chat_message_broadcasts_to_participants(self):
        sender = await self.connect_user(self.user1)
        receiver = await self.connect_user(self.user2)

        await sender.send_to(text_data=json.dumps({"action": "message", "content": "Hello world"}))

        sender_response = json.loads(await sender.receive_from())
        receiver_response = json.loads(await receiver.receive_from())

        self.assertEqual(sender_response["action"], "message")
        self.assertEqual(sender_response["content"], "Hello world")
        self.assertEqual(receiver_response["action"], "message")
        self.assertEqual(receiver_response["content"], "Hello world")
        self.assertEqual(sender_response["message_id"], receiver_response["message_id"])

        await sender.disconnect()
        await receiver.disconnect()

    async def test_read_receipt_is_forwarded_to_group(self):
        sender = await self.connect_user(self.user1)
        receiver = await self.connect_user(self.user2)

        await sender.send_to(text_data=json.dumps({"action": "message", "content": "Please read this"}))
        message_event = json.loads(await sender.receive_from())
        await receiver.receive_from()

        await receiver.send_to(text_data=json.dumps({"action": "read", "message_id": message_event["message_id"]}))
        receipt_event = json.loads(await sender.receive_from())

        self.assertEqual(receipt_event["action"], "read")
        self.assertEqual(receipt_event["message_id"], message_event["message_id"])
        self.assertEqual(receipt_event["reader_id"], self.user2.id)

        await sender.disconnect()
        await receiver.disconnect()

    async def test_nonparticipant_connection_is_rejected(self):
        outsider = User.objects.create_user(username="outsider", password="pass")
        communicator = WebsocketCommunicator(ChatConsumer.as_asgi(), f"/ws/chat/{self.conversation.id}/")
        communicator.scope["user"] = outsider
        communicator.scope["url_route"] = {"kwargs": {"conversation_id": str(self.conversation.id)}}

        connected, _ = await communicator.connect()
        self.assertFalse(connected)
        await communicator.disconnect()

    async def connect_user(self, user):
        communicator = WebsocketCommunicator(ChatConsumer.as_asgi(), f"/ws/chat/{self.conversation.id}/")
        communicator.scope["user"] = user
        communicator.scope["url_route"] = {"kwargs": {"conversation_id": str(self.conversation.id)}}

        connected, _ = await communicator.connect()
        self.assertTrue(connected)
        return communicator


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
