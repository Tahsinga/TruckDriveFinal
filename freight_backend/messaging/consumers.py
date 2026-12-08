import json

from django.utils import timezone
from channels.db import database_sync_to_async
from channels.generic.websocket import AsyncWebsocketConsumer
from .models import ChatRoom, ChatMessage, OnlineUser
from accounts.models import User
from .services import create_message, message_payload, user_chat_group


class ChatConsumer(AsyncWebsocketConsumer):
	def get_user(self, user_id):
		return User.objects.get(id=user_id)

	def get_online_users(self):
		online_users = OnlineUser.objects.all()
		return [online.user.id for online in online_users]

	def add_online_user(self, user):
		try:
			OnlineUser.objects.get_or_create(user=user)
		except Exception:
			pass

	def delete_online_user(self, user):
		try:
			OnlineUser.objects.filter(user=user).delete()
		except Exception:
			pass

	def save_message(self, message, user_id, room_id, client_id=""):
		user_obj = User.objects.get(id=user_id)
		chat_obj = ChatRoom.objects.get(roomId=room_id)
		# Saves, flags admin messages important, and notifies the others.
		msg = create_message(chat_obj, user_obj, message, client_id)
		return message_payload(msg)

	# ---- Ticks ------------------------------------------------------------
	def mark_receipts(self, room_id, reader_id, status, keys=None):
		"""Mark other people's messages in a room delivered/read by this
		user. Returns {room_id: [keys]} of messages that changed."""
		now = timezone.now()
		qs = ChatMessage.objects.filter(chat__roomId=room_id).exclude(user_id=reader_id)
		if status == "read":
			qs = qs.filter(read_at__isnull=True)
		else:
			qs = qs.filter(delivered_at__isnull=True)
		changed = list(qs)
		if keys is not None:
			wanted = set(keys)
			changed = [m for m in changed if m.key in wanted]
		if not changed:
			return []
		ids = [m.pk for m in changed]
		if status == "read":
			ChatMessage.objects.filter(pk__in=ids).update(read_at=now)
			ChatMessage.objects.filter(pk__in=ids, delivered_at__isnull=True).update(delivered_at=now)
		else:
			ChatMessage.objects.filter(pk__in=ids).update(delivered_at=now)
		return [m.key for m in changed]

	def mark_all_delivered(self, reader_id, room_ids):
		"""On connect: everything sent to this user while they were away has
		now reached their app."""
		out = {}
		for room_id in room_ids:
			keys = self.mark_receipts(room_id, reader_id, "delivered")
			if keys:
				out[room_id] = keys
		return out

	async def broadcast_receipt(self, room_id, status, keys):
		await self.channel_layer.group_send(
			room_id,
			{
				"type": "chat_message",
				"message": {
					"action": "receipt",
					"roomId": room_id,
					"status": status,
					"keys": keys,
					"by": self.userId,
				},
				"sender_channel_name": self.channel_name,
			},
		)

	async def send_online_user_list(self):
		online_user_list = await database_sync_to_async(self.get_online_users)()
		chat_message = {
			"type": "chat_message",
			"message": {"action": "onlineUser", "userList": online_user_list},
		}
		await self.channel_layer.group_send("onlineUser", chat_message)

	async def connect(self):
		route_user_id = self.scope["url_route"]["kwargs"]["userId"]
		auth_user = self.scope.get("user")

		# The JWT/session middleware (config/ws_auth.py) already resolved the
		# real caller into scope["user"] -- never trust the route userId on
		# its own, or any client could connect as (and read/send messages as)
		# an arbitrary other user.
		if (
			not auth_user
			or not auth_user.is_authenticated
			or str(auth_user.pk) != str(route_user_id)
		):
			await self.close(code=4003)
			return

		self.user = auth_user
		self.userId = auth_user.pk
		self.userRooms = await database_sync_to_async(list)(
			ChatRoom.objects.filter(member=self.userId)
		)
		for room in self.userRooms:
			await self.channel_layer.group_add(room.roomId, self.channel_name)
		await self.channel_layer.group_add("onlineUser", self.channel_name)
		await self.channel_layer.group_add(user_chat_group(self.userId), self.channel_name)
		await database_sync_to_async(self.add_online_user)(self.user)
		await self.send_online_user_list()
		await self.accept()

		# Messages sent to us while we were away are now delivered: tell the
		# senders (their single tick becomes a double tick).
		delivered = await database_sync_to_async(self.mark_all_delivered)(
			self.userId, [room.roomId for room in self.userRooms]
		)
		for room_id, keys in delivered.items():
			await self.broadcast_receipt(room_id, "delivered", keys)

	async def disconnect(self, close_code):
		if not hasattr(self, "userRooms"):
			return  # rejected before connect finished -- nothing was set up
		await database_sync_to_async(self.delete_online_user)(self.user)
		await self.send_online_user_list()
		await self.channel_layer.group_discard(user_chat_group(self.userId), self.channel_name)
		for room in self.userRooms:
			await self.channel_layer.group_discard(room.roomId, self.channel_name)

	async def receive(self, text_data):
		text_data_json = json.loads(text_data)
		action = text_data_json.get("action")
		roomId = text_data_json.get("roomId")

		# Only allow acting in rooms this authenticated user is actually a
		# member of -- otherwise any connected client could post into (or
		# eavesdrop on, via group_send) an arbitrary room by guessing its id.
		if not any(room.roomId == roomId for room in self.userRooms):
			return

		chat_message = {}
		if action == "message":
			message = text_data_json.get("message")
			# Sender is always the authenticated connection's user -- never
			# the client-supplied "user" field, or any client could send
			# messages that appear to come from someone else.
			chat_message = await database_sync_to_async(self.save_message)(
				message, self.userId, roomId, text_data_json.get("clientMessageId") or ""
			)
			# Confirm to the sender it reached the server (single tick).
			await self.send(text_data=json.dumps({
				"action": "sent",
				"roomId": roomId,
				"id": chat_message["id"],
				"clientMessageId": chat_message["clientMessageId"],
				"createdAt": chat_message["createdAt"],
			}))
		elif action in ("delivered", "read"):
			keys = text_data_json.get("keys")
			if keys is not None and not isinstance(keys, list):
				return
			changed = await database_sync_to_async(self.mark_receipts)(
				roomId, self.userId, action, keys
			)
			if changed:
				await self.broadcast_receipt(roomId, action, changed)
			return
		elif action == "typing":
			chat_message = text_data_json
		await self.channel_layer.group_send(
			roomId,
			{
				"type": "chat_message",
				"message": chat_message,
				"sender_channel_name": self.channel_name,
			},
		)

	async def chat_message(self, event):
		if event.get("sender_channel_name") == self.channel_name:
			return
		message = event["message"]
		await self.send(text_data=json.dumps(message))

	async def join_room(self, event):
		"""A chat was created for this user while connected (e.g. an admin
		messaged them): start receiving it live and tell the app."""
		room_id = event.get("roomId")
		if not room_id or any(room.roomId == room_id for room in self.userRooms):
			return
		room = await database_sync_to_async(
			lambda: ChatRoom.objects.filter(roomId=room_id, member=self.userId).first()
		)()
		if room is None:
			return
		self.userRooms.append(room)
		await self.channel_layer.group_add(room_id, self.channel_name)
		await self.send(text_data=json.dumps({"action": "room_added", "roomId": room_id}))
