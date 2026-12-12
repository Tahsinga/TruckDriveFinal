from asgiref.sync import async_to_sync
from channels.layers import get_channel_layer
from django.db.models import Q
from django.utils import timezone
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework import status
from rest_framework.generics import ListAPIView
from rest_framework.pagination import LimitOffsetPagination
from rest_framework.permissions import IsAuthenticated

from accounts.models import User
from accounts.serializers import UserSerializer
from marketplace.permissions import IsAdmin
from calling.models import CallSession

from .serializers import ChatRoomSerializer, ChatMessageSerializer, ContactSerializer
from .models import ChatRoom, ChatMessage
from .services import (
	ADMIN_ROOM_TYPE, MAX_MESSAGE_LENGTH, broadcast_to_room, create_message,
	get_or_create_admin_room, mark_room_read, message_payload,
)

class ChatRoomView(APIView):
	def get(self, request, userId):
		chatRooms = ChatRoom.objects.filter(member=userId)
		serializer = ChatRoomSerializer(
			chatRooms, many=True, context={"request": request}
		)
		return Response(serializer.data, status=status.HTTP_200_OK)

	def post(self, request):
		serializer = ChatRoomSerializer(
			data=request.data, context={"request": request}
		)
		if serializer.is_valid():
			serializer.save()
			return Response(serializer.data, status=status.HTTP_200_OK)
		return Response(serializer.errors, status=status.HTTP_400_BAD_REQUEST)


class ContactsView(APIView):
	permission_classes = [IsAuthenticated]

	def get(self, request, userId):
		if request.user.id != userId and not getattr(request.user, "is_admin", False):
			return Response(
				{"detail": "You do not have permission to view these contacts."},
				status=status.HTTP_403_FORBIDDEN,
			)

		contact_map = {}

		chat_rooms = (
			ChatRoom.objects.filter(member=userId)
			.prefetch_related("member", "chatmessage_set")
			.order_by("id")
		)
		for room in chat_rooms:
			members = list(room.member.all())
			if len(members) < 2:
				continue

			other_members = [member for member in members if member.id != userId]
			if not other_members:
				continue

			messages = list(room.chatmessage_set.all())
			last_message = max(messages, key=lambda message: message.timestamp) if messages else None
			candidate_activity = last_message.timestamp if last_message else None

			for other_member in other_members:
				existing = contact_map.get(other_member.id)
				if existing is None or (
					candidate_activity is not None
					and (existing["last_activity_at"] is None or candidate_activity > existing["last_activity_at"])
				):
					contact_map[other_member.id] = {
						"user": UserSerializer(other_member).data,
						"room_id": room.roomId,
						"room_name": room.name,
						"last_activity_at": candidate_activity,
						"source": "chat",
					}

		call_sessions = (
			CallSession.objects.filter(Q(caller_id=userId) | Q(callee_id=userId))
			.select_related("caller", "callee")
			.order_by("-created_at")
		)
		for session in call_sessions:
			other_user = session.callee if session.caller_id == userId else session.caller
			if other_user is None:
				continue

			existing = contact_map.get(other_user.id)
			candidate_activity = session.created_at
			if existing is None or (
				candidate_activity is not None
				and (existing["last_activity_at"] is None or candidate_activity > existing["last_activity_at"])
			):
				contact_map[other_user.id] = {
					"user": UserSerializer(other_user).data,
					"room_id": existing["room_id"] if existing else None,
					"room_name": existing["room_name"] if existing else None,
					"last_activity_at": candidate_activity,
					"source": existing["source"] if existing else "call",
				}

		contacts = sorted(
			contact_map.values(),
			# Most recent first; people never talked to (a chat with no
			# messages yet) after them. Mixing dates and ids here crashed.
			key=lambda item: (
				item["last_activity_at"] is not None,
				item["last_activity_at"].timestamp() if item["last_activity_at"] else item["user"]["id"],
			),
			reverse=True,
		)

		serializer = ContactSerializer(contacts, many=True)
		return Response(serializer.data, status=status.HTTP_200_OK)

class MessagesView(ListAPIView):
	serializer_class = ChatMessageSerializer
	pagination_class = LimitOffsetPagination
    
	def get_queryset(self):
		
		roomId = self.kwargs['roomId']
		# Only members may read a room's history.
		return ChatMessage.objects.filter(
			chat__roomId=roomId, chat__member=self.request.user
		).exclude(
			hidden_for=self.request.user  # deleted "for me"
		).order_by('-timestamp')


class DeleteMessagesView(APIView):
	"""POST /api/messaging/chats/<roomId>/delete
	{"keys": [...], "scope": "me" | "everyone"}

	- "me": hide the messages for this user only (any author).
	- "everyone": only your own messages; the text is wiped and both sides
	  see "This message was deleted". The other phone is told live.
	"""

	permission_classes = [IsAuthenticated]

	def post(self, request, roomId):
		keys = request.data.get("keys")
		scope = request.data.get("scope", "me")
		if not isinstance(keys, list) or not keys or scope not in ("me", "everyone"):
			return Response(
				{"detail": "Send keys (a list) and scope 'me' or 'everyone'."},
				status=status.HTTP_400_BAD_REQUEST,
			)
		room = ChatRoom.objects.filter(roomId=roomId, member=request.user).first()
		if room is None:
			return Response({"detail": "Chat not found."}, status=status.HTTP_404_NOT_FOUND)

		wanted = {str(k) for k in keys}
		messages = [m for m in ChatMessage.objects.filter(chat=room) if m.key in wanted]

		if scope == "everyone":
			mine = [m for m in messages if m.user_id == request.user.id]
			if len(mine) != len(messages):
				return Response(
					{"detail": "You can only delete your own messages for everyone."},
					status=status.HTTP_403_FORBIDDEN,
				)
			now = timezone.now()
			for m in mine:
				m.deleted_at = now
				m.message = ""
				m.save(update_fields=["deleted_at", "message"])
			done = [m.key for m in mine]
			if done:
				async_to_sync(get_channel_layer().group_send)(
					room.roomId,
					{
						"type": "chat_message",
						"message": {
							"action": "deleted",
							"roomId": room.roomId,
							"keys": done,
							"by": request.user.id,
						},
					},
				)
			return Response({"deleted": done, "scope": "everyone"})

		for m in messages:
			m.hidden_for.add(request.user)
		return Response({"deleted": [m.key for m in messages], "scope": "me"})


# ---- Admin dashboard ------------------------------------------------------
# The dashboard has no chat socket, so it starts chats, sends and marks read
# over HTTP. Sends still reach phones live (room broadcast) and by push.

def _room_for_member(room_id, user):
	room = ChatRoom.objects.filter(roomId=room_id, member=user).first()
	if room is None and getattr(user, "role", "") == "admin":
		# Support chats are shared by every admin: joining on first use.
		room = ChatRoom.objects.filter(roomId=room_id, type=ADMIN_ROOM_TYPE).first()
		if room is not None:
			room.member.add(user)
	return room


class AdminChatsView(APIView):
	"""GET  /api/messaging/admin/chats  -> this admin's chats, newest first
	POST /api/messaging/admin/chats  {"user_id": 5} -> open (or reuse) a chat
	                                   with that driver/shipper."""

	permission_classes = [IsAdmin]

	def get(self, request):
		out = []
		# This admin's chats plus every Support chat (shared by all admins).
		rooms = (ChatRoom.objects.filter(Q(member=request.user) | Q(type=ADMIN_ROOM_TYPE))
		         .prefetch_related("member").distinct())
		for room in rooms:
			others = [m for m in room.member.all()
			          if m.id != request.user.id and getattr(m, "role", "") != "admin"]
			if not others:
				continue
			msgs = ChatMessage.objects.filter(chat=room).exclude(hidden_for=request.user)
			last = msgs.order_by("-timestamp").first()
			out.append({
				"room_id": room.roomId,
				"type": room.type,
				"name": room.name,
				"others": UserSerializer(others, many=True).data,
				"last_message": ChatMessageSerializer(last).data if last else None,
				"unread": msgs.filter(read_at__isnull=True).exclude(user__role="admin").count(),
			})
		out.sort(
			key=lambda c: (c["last_message"] or {}).get("timestamp") or "",
			reverse=True,
		)
		return Response(out)

	def post(self, request):
		try:
			user_id = int(request.data.get("user_id"))
		except (TypeError, ValueError):
			return Response({"detail": "Send user_id."}, status=status.HTTP_400_BAD_REQUEST)
		target = User.objects.filter(pk=user_id).first()
		if target is None or target.id == request.user.id:
			return Response({"detail": "User not found."}, status=status.HTTP_404_NOT_FOUND)
		if target.role == "admin":
			return Response({"detail": "Choose a driver or shipper."},
			                status=status.HTTP_400_BAD_REQUEST)
		room, created = get_or_create_admin_room(request.user, target)
		return Response(
			{"room_id": room.roomId, "name": room.name, "other": UserSerializer(target).data},
			status=status.HTTP_201_CREATED if created else status.HTTP_200_OK,
		)


class SendMessageView(APIView):
	"""POST /api/messaging/chats/<roomId>/send  {"message": "..."}
	Any member may send; same save/notify path as the chat socket."""

	permission_classes = [IsAuthenticated]

	def post(self, request, roomId):
		room = _room_for_member(roomId, request.user)
		if room is None:
			return Response({"detail": "Chat not found."}, status=status.HTTP_404_NOT_FOUND)
		text = str(request.data.get("message") or "").strip()
		if not text:
			return Response({"detail": "Enter a message."}, status=status.HTTP_400_BAD_REQUEST)
		if len(text) > MAX_MESSAGE_LENGTH:
			return Response(
				{"detail": f"Messages can be at most {MAX_MESSAGE_LENGTH} characters."},
				status=status.HTTP_400_BAD_REQUEST,
			)
		msg = create_message(room, request.user, text, request.data.get("client_id") or "")
		broadcast_to_room(room.roomId, message_payload(msg))
		return Response(ChatMessageSerializer(msg).data, status=status.HTTP_201_CREATED)


class MarkReadView(APIView):
	"""POST /api/messaging/chats/<roomId>/read -- the sender's ticks turn blue."""

	permission_classes = [IsAuthenticated]

	def post(self, request, roomId):
		room = _room_for_member(roomId, request.user)
		if room is None:
			return Response({"detail": "Chat not found."}, status=status.HTTP_404_NOT_FOUND)
		return Response({"read": mark_room_read(room, request.user)})
