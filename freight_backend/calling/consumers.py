import json
import uuid
from django.contrib.auth import get_user_model
from django.utils import timezone
from channels.db import database_sync_to_async
from channels.generic.websocket import AsyncWebsocketConsumer

from .models import CallEvent, CallSession
from notifications.fcm import send_push_to_user_ids

User = get_user_model()


class CallConsumer(AsyncWebsocketConsumer):
	"""WebSocket signaling consumer for 1:1 WebRTC calls."""

	VALID_ACTIONS = {
		"call_invite",
		"call_ringing",
		"call_accept",
		"call_reject",
		"webrtc_offer",
		"webrtc_answer",
		"webrtc_ice",
		"call_end",
	}
	VALID_CALL_TYPES = {
		CallSession.CallType.AUDIO,
		CallSession.CallType.VIDEO,
	}

	def _user_group(self, user_id):
		return f"call_user_{user_id}"

	def _resolve_session(self, action, from_user_id, to_user_id, call_id, call_type):
		if action == "call_invite":
			call_session = None
			if call_id:
				call_session = CallSession.objects.filter(call_id=call_id).first()
			if call_session:
				if call_session.status in {
					CallSession.Status.ENDED,
					CallSession.Status.REJECTED,
					CallSession.Status.MISSED,
					CallSession.Status.FAILED,
				}:
					call_session.status = CallSession.Status.INITIATED
					call_session.ended_at = None
					call_session.ended_by = None
					call_session.save(
						update_fields=["status", "ended_at", "ended_by", "updated_at"]
					)
				return call_session

			caller = User.objects.get(id=from_user_id)
			callee = User.objects.get(id=to_user_id)
			return CallSession.objects.create(
				call_id=call_id or uuid.uuid4(),
				caller=caller,
				callee=callee,
				call_type=call_type or CallSession.CallType.AUDIO,
				status=CallSession.Status.INITIATED,
			)

		if not call_id:
			return None

		return CallSession.objects.filter(call_id=call_id).first()

	def _update_session_status(self, call_session, action, actor_id):
		if not call_session:
			return

		if action == "call_ringing":
			call_session.status = CallSession.Status.RINGING
			call_session.save(update_fields=["status", "updated_at"])
		elif action == "call_accept":
			call_session.status = CallSession.Status.ACCEPTED
			call_session.started_at = call_session.started_at or timezone.now()
			call_session.save(update_fields=["status", "started_at", "updated_at"])
		elif action == "call_reject":
			call_session.status = CallSession.Status.REJECTED
			call_session.ended_at = timezone.now()
			call_session.ended_by_id = actor_id
			call_session.save(update_fields=["status", "ended_at", "ended_by", "updated_at"])
		elif action == "call_end":
			call_session.status = CallSession.Status.ENDED
			call_session.ended_at = timezone.now()
			call_session.ended_by_id = actor_id
			call_session.save(update_fields=["status", "ended_at", "ended_by", "updated_at"])

	def _create_call_event(self, call_session, action, from_user_id, to_user_id, payload):
		if not call_session:
			return
		CallEvent.objects.create(
			session=call_session,
			event_type=action,
			from_user_id=from_user_id,
			to_user_id=to_user_id,
			payload=payload,
		)

	@database_sync_to_async
	def _persist_signal(self, action, from_user_id, to_user_id, call_id, call_type, payload):
		call_session = self._resolve_session(
			action=action,
			from_user_id=from_user_id,
			to_user_id=to_user_id,
			call_id=call_id,
			call_type=call_type,
		)
		self._update_session_status(call_session, action, from_user_id)
		self._create_call_event(call_session, action, from_user_id, to_user_id, payload)
		return str(call_session.call_id) if call_session else None

	async def _notify_presence(self, state):
		await self.channel_layer.group_send(
			"call_presence",
			{
				"type": "presence_event",
				"payload": {
					"action": "presence",
					"state": state,
					"userId": self.user_id,
				},
			},
		)

	async def connect(self):
		route_user_id = self.scope["url_route"]["kwargs"].get("userId")
		if not route_user_id:
			await self.close(code=4001)
			return
		try:
			route_user_id = int(route_user_id)
		except (TypeError, ValueError):
			await self.close(code=4002)
			return

		# The JWT/session middleware (config/ws_auth.py) already resolved the
		# real caller into scope["user"] -- never trust the route userId on
		# its own, or any client could connect as an arbitrary other user and
		# hijack/impersonate their calls.
		auth_user = self.scope.get("user")
		if (
			not auth_user
			or not auth_user.is_authenticated
			or auth_user.pk != route_user_id
		):
			await self.close(code=4003)
			return

		self.user_id = route_user_id
		# Cached here (not re-queried per-signal) so callee UIs can show a real
		# name instead of "User #<id>" -- was previously not sent at all.
		display_name = (
			f"{auth_user.first_name} {auth_user.last_name}".strip()
			or auth_user.username
		)
		self.user_name = display_name
		await self.channel_layer.group_add(self._user_group(self.user_id), self.channel_name)
		await self.channel_layer.group_add("call_presence", self.channel_name)
		await self.accept()
		await self._notify_presence("online")

	async def disconnect(self, close_code):
		if hasattr(self, "user_id") and self.user_id:
			await self._notify_presence("offline")
			await self.channel_layer.group_discard(self._user_group(self.user_id), self.channel_name)
		await self.channel_layer.group_discard("call_presence", self.channel_name)

	async def receive(self, text_data):
		try:
			payload = json.loads(text_data)
		except json.JSONDecodeError:
			await self.send(text_data=json.dumps({"action": "error", "detail": "Invalid JSON."}))
			return

		action = payload.get("action")
		room_id = payload.get("roomId")
		target_user_id = payload.get("targetUserId")
		call_id = payload.get("callId")
		call_type = payload.get("callType")

		if action not in self.VALID_ACTIONS:
			await self.send(
				text_data=json.dumps(
					{
						"action": "error",
						"detail": f"Unsupported action: {action}",
					}
				)
			)
			return

		if not room_id:
			await self.send(
				text_data=json.dumps(
					{
						"action": "error",
						"detail": "roomId is required.",
					}
				)
			)
			return

		if not target_user_id:
			await self.send(
				text_data=json.dumps(
					{
						"action": "error",
						"detail": "targetUserId is required.",
					}
				)
			)
			return

		try:
			target_user_id = int(target_user_id)
		except (TypeError, ValueError):
			await self.send(
				text_data=json.dumps(
					{
						"action": "error",
						"detail": "targetUserId must be an integer.",
					}
				)
			)
			return

		if call_id:
			try:
				call_id = uuid.UUID(str(call_id))
			except (ValueError, TypeError):
				await self.send(
					text_data=json.dumps(
						{
							"action": "error",
							"detail": "callId must be a valid UUID.",
						}
					)
				)
				return

		if call_type and call_type not in self.VALID_CALL_TYPES:
			await self.send(
				text_data=json.dumps(
					{
						"action": "error",
						"detail": "callType must be 'audio' or 'video'.",
					}
				)
			)
			return

		try:
			persisted_call_id = await self._persist_signal(
				action=action,
				from_user_id=self.user_id,
				to_user_id=target_user_id,
				call_id=call_id,
				call_type=call_type,
				payload=payload,
			)
		except User.DoesNotExist:
			await self.send(
				text_data=json.dumps(
					{
						"action": "error",
						"detail": "Caller or target user not found.",
					}
				)
			)
			return
		except Exception:
			await self.send(
				text_data=json.dumps(
					{
						"action": "error",
						"detail": "Unable to persist call signal.",
					}
				)
			)
			return
		if action == "call_invite" and persisted_call_id:
			call_id = persisted_call_id

		signal_payload = {
			"action": action,
			"roomId": room_id,
			"fromUserId": self.user_id,
			"fromUserName": self.user_name,
			"targetUserId": target_user_id,
			"callId": str(call_id) if call_id else None,
			"callType": call_type,
			"sdp": payload.get("sdp"),
			"candidate": payload.get("candidate"),
			"meta": payload.get("meta", {}),
		}

		await self.channel_layer.group_send(
			self._user_group(target_user_id),
			{
				"type": "signal_message",
				"payload": signal_payload,
			},
		)

		if action == "call_invite":
			# Wake the callee's app if it isn't connected to this socket
			# (backgrounded/killed) -- the WS group_send above only reaches
			# an already-open connection.
			send_push_to_user_ids(
				[target_user_id],
				title="Incoming call",
				body=f"{self.user_name} is calling you",
				data={
					"type": "call_invite",
					"call_id": str(call_id) if call_id else None,
					"caller_id": self.user_id,
					"caller_name": self.user_name,
					"room_id": room_id,
					"call_type": call_type or CallSession.CallType.AUDIO,
				},
			)

		await self.send(
			text_data=json.dumps(
				{
					"action": "ack",
					"event": action,
					"roomId": room_id,
					"targetUserId": target_user_id,
					"callId": str(call_id) if call_id else None,
				}
			)
		)

	async def signal_message(self, event):
		await self.send(text_data=json.dumps(event["payload"]))

	async def presence_event(self, event):
		payload = event["payload"]
		if payload.get("userId") == self.user_id:
			return
		await self.send(text_data=json.dumps(payload))
