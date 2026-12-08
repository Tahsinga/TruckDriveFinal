import os
from unittest import mock

from asgiref.sync import async_to_sync
from channels.testing import WebsocketCommunicator
from django.contrib.auth import get_user_model
from django.test import TransactionTestCase
from django.urls import reverse
from rest_framework.test import APIClient
from rest_framework_simplejwt.tokens import AccessToken

from config.asgi import application

User = get_user_model()


class CallSignalingFlowTests(TransactionTestCase):
    """The handshake the app uses: invite -> callee accepts -> caller sends
    the offer -> callee answers -> ICE both ways. The offer must only be sent
    after the callee's call screen is connected, or it's lost."""

    def setUp(self):
        self.caller = User.objects.create_user(username="caller", password="x", role="shipper")
        self.callee = User.objects.create_user(username="callee", password="x", role="driver")

    def _socket(self, user):
        token = str(AccessToken.for_user(user))
        return WebsocketCommunicator(application, f"/ws/users/{user.id}/call/?token={token}")

    @mock.patch("calling.consumers.send_push_to_user_ids")
    def test_full_handshake(self, _push):
        async_to_sync(self._handshake)()

    async def _handshake(self):
        room = f"voice-{min(self.caller.id, self.callee.id)}-{max(self.caller.id, self.callee.id)}"
        caller, callee = self._socket(self.caller), self._socket(self.callee)
        self.assertTrue((await caller.connect())[0])
        self.assertTrue((await callee.connect())[0])
        await caller.receive_json_from(timeout=2)  # callee's presence "online"

        def msg(action, target, **extra):
            return {"action": action, "roomId": room, "targetUserId": target.id,
                    "callType": "audio", **extra}

        # 1. Invite reaches the callee.
        await caller.send_json_to(msg("call_invite", self.callee))
        ack = await caller.receive_json_from(timeout=2)
        self.assertEqual(ack["action"], "ack")
        call_id = ack["callId"]
        invite = await callee.receive_json_from(timeout=2)
        self.assertEqual(invite["action"], "call_invite")
        self.assertEqual(invite["fromUserId"], self.caller.id)

        # 2. Callee's call screen is up and accepts -> caller is told.
        await callee.send_json_to(msg("call_accept", self.caller, callId=call_id))
        await callee.receive_json_from(timeout=2)  # ack
        accepted = await caller.receive_json_from(timeout=2)
        self.assertEqual(accepted["action"], "call_accept")

        # 3. Only now the caller sends the offer; the callee receives it.
        sdp = {"type": "offer", "sdp": "v=0..."}
        await caller.send_json_to(msg("webrtc_offer", self.callee, callId=call_id, sdp=sdp))
        await caller.receive_json_from(timeout=2)  # ack
        offer = await callee.receive_json_from(timeout=2)
        self.assertEqual(offer["action"], "webrtc_offer")
        self.assertEqual(offer["sdp"], sdp)

        # 4. Answer and ICE flow back.
        answer = {"type": "answer", "sdp": "v=0..."}
        await callee.send_json_to(msg("webrtc_answer", self.caller, callId=call_id, sdp=answer))
        await callee.receive_json_from(timeout=2)
        got = await caller.receive_json_from(timeout=2)
        self.assertEqual(got["action"], "webrtc_answer")
        self.assertEqual(got["sdp"], answer)

        cand = {"candidate": "candidate:1 1 udp 1 1.2.3.4 5 typ host", "sdpMid": "0", "sdpMLineIndex": 0}
        await callee.send_json_to(msg("webrtc_ice", self.caller, callId=call_id, candidate=cand))
        await callee.receive_json_from(timeout=2)
        ice = await caller.receive_json_from(timeout=2)
        self.assertEqual(ice["candidate"], cand)

        await caller.disconnect()
        await callee.disconnect()

    def test_signals_sent_before_callee_connects_are_lost(self):
        """Why the old order failed: nothing is queued for a socket that
        isn't open yet, so an offer sent before the callee's call screen
        connects never arrives."""
        async_to_sync(self._lost_before_connect)()

    async def _lost_before_connect(self):
        room = f"voice-{min(self.caller.id, self.callee.id)}-{max(self.caller.id, self.callee.id)}"
        caller = self._socket(self.caller)
        await caller.connect()
        await caller.send_json_to({
            "action": "webrtc_offer", "roomId": room, "targetUserId": self.callee.id,
            "callType": "audio", "sdp": {"type": "offer", "sdp": "v=0"},
        })
        await caller.receive_json_from(timeout=2)  # ack
        late_callee = self._socket(self.callee)
        await late_callee.connect()
        self.assertTrue(await late_callee.receive_nothing(timeout=0.5))
        await caller.disconnect()
        await late_callee.disconnect()


class IceServersEndpointTests(TransactionTestCase):
    def setUp(self):
        self.user = User.objects.create_user(username="u", password="x", role="driver")
        self.client = APIClient()
        self.client.force_authenticate(self.user)

    def test_defaults_to_stun_only(self):
        with mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("WEBRTC_TURN_URLS", None)
            res = self.client.get(reverse("ice-servers"))
        self.assertEqual(res.status_code, 200)
        self.assertFalse(res.data["hasTurn"])
        self.assertTrue(res.data["iceServers"][0]["urls"][0].startswith("stun:"))

    def test_includes_turn_when_configured(self):
        env = {
            "WEBRTC_TURN_URLS": "turn:turn.example.com:3478,turns:turn.example.com:5349",
            "WEBRTC_TURN_USERNAME": "user",
            "WEBRTC_TURN_CREDENTIAL": "secret",
        }
        with mock.patch.dict(os.environ, env):
            res = self.client.get(reverse("ice-servers"))
        turn = res.data["iceServers"][1]
        self.assertTrue(res.data["hasTurn"])
        self.assertEqual(turn["urls"], ["turn:turn.example.com:3478", "turns:turn.example.com:5349"])
        self.assertEqual(turn["username"], "user")
        self.assertEqual(turn["credential"], "secret")

    def test_requires_login(self):
        res = APIClient().get(reverse("ice-servers"))
        self.assertIn(res.status_code, (401, 403))
