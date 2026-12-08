"""Chat logic shared by the WebSocket consumer and the HTTP endpoints the
admin dashboard uses (the dashboard has no chat socket of its own)."""

from asgiref.sync import async_to_sync
from channels.layers import get_channel_layer
from django.utils import timezone

from notifications.models import Notification
from notifications.utils import send_user_notification

from .models import ChatMessage, ChatRoom

ADMIN_ROOM_TYPE = "ADMIN"
ADMIN_ROOM_NAME = "TruckRequest Support"  # what drivers/shippers see in their chat list
MAX_MESSAGE_LENGTH = ChatMessage._meta.get_field("message").max_length


def display_name(user):
    full = f"{user.first_name or ''} {user.last_name or ''}".strip()
    return full or user.username


def is_admin(user):
    return getattr(user, "role", "") == "admin"


def user_chat_group(user_id):
    """Every chat socket of a user joins this group, so a room created while
    they're connected can be added to their live connection."""
    return f"chatuser_{user_id}"


def message_payload(msg):
    """The socket frame both apps already understand for a new message."""
    user = msg.user
    return {
        "action": "message",
        "id": msg.key,
        "serverId": msg.pk,
        "clientMessageId": msg.client_id or None,
        "user": user.id if user else None,
        "username": user.username if user else "unknown",
        "roomId": msg.chat.roomId,
        "message": msg.message,
        "important": msg.is_important,
        "userImage": None,
        "userName": display_name(user) if user else "Unknown",
        "timestamp": str(msg.timestamp),
        "createdAt": msg.timestamp.isoformat(),
    }


def create_message(room, sender, text, client_id="", notify=True):
    """Save a message and notify the other members (WebSocket + push).

    Messages from admins are flagged important: the phone shows them with an
    IMPORTANT banner and on a high-priority notification channel."""
    important = is_admin(sender)
    msg = ChatMessage.objects.create(
        chat=room,
        user=sender,
        message=text,
        client_id=(client_id or "")[:64],
        is_important=important,
    )

    if important:
        title = "Important message from TruckRequest"
    else:
        title = f"New message from {display_name(sender)}"

    if not notify:
        return msg
    for recipient in room.member.exclude(id=sender.id).exclude(role="admin"):
        try:
            send_user_notification(
                user=recipient,
                title=title,
                message=text,
                notification_type=Notification.NotificationType.SYSTEM,
                data={
                    "kind": "chat",
                    "roomId": room.roomId,
                    "chatMessageId": msg.id,
                    "senderId": sender.id,
                    "important": important,
                },
            )
        except Exception:
            # A failed notification must not block delivery of the message.
            pass
    return msg


def broadcast_to_room(room_id, frame):
    """Send a frame to every chat socket in the room (from sync code)."""
    async_to_sync(get_channel_layer().group_send)(
        room_id, {"type": "chat_message", "message": frame}
    )


def get_or_create_admin_room(admin, user):
    """The user's one "TruckRequest Support" chat. Every admin shares it, so
    the driver/shipper sees a single support thread whoever writes."""
    room = ChatRoom.objects.filter(type=ADMIN_ROOM_TYPE, member=user).order_by("id").first()
    if room is not None:
        if not room.member.filter(id=admin.id).exists():
            room.member.add(admin)
        return room, False
    room = ChatRoom.objects.create(type=ADMIN_ROOM_TYPE, name=ADMIN_ROOM_NAME)
    room.member.set([admin.id, user.id])
    # If their app is open, add the new chat to its live connection now.
    async_to_sync(get_channel_layer().group_send)(
        user_chat_group(user.id), {"type": "join_room", "roomId": room.roomId}
    )
    return room, True


def post_announcement(admin, users, title, message):
    """Drop an announcement into each user's Support chat (no extra push:
    the announcement itself already sends one). Returns how many got it."""
    text = f"\U0001F4E3 {title}\n\n{message}"[:MAX_MESSAGE_LENGTH]
    n = 0
    for user in users:
        room, _ = get_or_create_admin_room(admin, user)
        msg = create_message(room, admin, text, notify=False)
        try:
            broadcast_to_room(room.roomId, message_payload(msg))
        except Exception:
            pass
        n += 1
    return n


def mark_room_read(room, reader):
    """Mark the other members' messages read by `reader`; returns the keys."""
    now = timezone.now()
    changed = list(
        ChatMessage.objects.filter(chat=room, read_at__isnull=True).exclude(user=reader)
    )
    if not changed:
        return []
    ids = [m.pk for m in changed]
    ChatMessage.objects.filter(pk__in=ids, delivered_at__isnull=True).update(delivered_at=now)
    ChatMessage.objects.filter(pk__in=ids).update(read_at=now)
    keys = [m.key for m in changed]
    broadcast_to_room(room.roomId, {
        "action": "receipt", "roomId": room.roomId,
        "status": "read", "keys": keys, "by": reader.id,
    })
    return keys
