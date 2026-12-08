from asgiref.sync import async_to_sync, sync_to_async
from channels.testing import WebsocketCommunicator
from django.contrib.auth import get_user_model
from django.test import TransactionTestCase
from rest_framework.test import APIClient
from rest_framework_simplejwt.tokens import AccessToken

from config.asgi import application
from messaging.models import ChatMessage, ChatRoom

User = get_user_model()


class DeleteMessagesTests(TransactionTestCase):
    def setUp(self):
        self.alice = User.objects.create_user(username="alice", password="x")
        self.bob = User.objects.create_user(username="bob", password="x")
        self.room = ChatRoom.objects.create(name="Load chat")
        self.room.member.set([self.alice, self.bob])
        self.a1 = ChatMessage.objects.create(chat=self.room, user=self.alice, message="one", client_id="a1")
        self.a2 = ChatMessage.objects.create(chat=self.room, user=self.alice, message="two", client_id="a2")
        self.b1 = ChatMessage.objects.create(chat=self.room, user=self.bob, message="hi", client_id="b1")

    def _api(self, user):
        api = APIClient()
        api.force_authenticate(user)
        return api

    def _delete(self, user, keys, scope):
        return self._api(user).post(
            f"/api/messaging/chats/{self.room.roomId}/delete",
            {"keys": keys, "scope": scope},
            format="json",
        )

    def _history_keys(self, user):
        res = self._api(user).get(f"/api/messaging/chats/{self.room.roomId}/messages")
        rows = res.data["results"] if isinstance(res.data, dict) else res.data
        return {r["key"]: r for r in rows}

    def test_delete_for_me_hides_only_for_me(self):
        res = self._delete(self.alice, ["a1", "b1"], "me")
        self.assertEqual(res.status_code, 200)
        self.assertEqual(set(self._history_keys(self.alice)), {"a2"})
        self.assertEqual(set(self._history_keys(self.bob)), {"a1", "a2", "b1"})

    def test_delete_many_for_everyone(self):
        res = self._delete(self.alice, ["a1", "a2"], "everyone")
        self.assertEqual(res.status_code, 200)
        for who in (self.alice, self.bob):
            rows = self._history_keys(who)
            self.assertIsNotNone(rows["a1"]["deleted_at"])
            self.assertEqual(rows["a1"]["message"], "")
            self.assertIsNone(rows["b1"]["deleted_at"])

    def test_cannot_delete_someone_elses_message_for_everyone(self):
        res = self._delete(self.alice, ["a1", "b1"], "everyone")
        self.assertEqual(res.status_code, 403)
        self.b1.refresh_from_db()
        self.a1.refresh_from_db()
        self.assertIsNone(self.b1.deleted_at)
        self.assertIsNone(self.a1.deleted_at)  # all-or-nothing

    def test_non_member_cannot_delete(self):
        eve = User.objects.create_user(username="eve", password="x")
        self.assertEqual(self._delete(eve, ["a1"], "me").status_code, 404)

    def test_other_phone_is_told_live(self):
        async_to_sync(self._live)()

    async def _live(self):
        token = str(AccessToken.for_user(self.bob))
        bob = WebsocketCommunicator(application, f"/ws/users/{self.bob.id}/chat/?token={token}")
        self.assertTrue((await bob.connect())[0])
        res = await sync_to_async(self._delete)(self.alice, ["a2"], "everyone")
        self.assertEqual(res.status_code, 200)
        for _ in range(10):
            m = await bob.receive_json_from(timeout=2)
            if m.get("action") == "deleted":
                self.assertEqual(m["keys"], ["a2"])
                break
        else:
            self.fail("bob was not told")
        await bob.disconnect()
