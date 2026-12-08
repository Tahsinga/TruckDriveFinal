from asgiref.sync import async_to_sync
from channels.layers import get_channel_layer
from .models import Notification
from .fcm import send_push_to_user, send_push_to_users

def send_user_notification(user, title, message, notification_type, data=None):
    """Sends a real-time notification to a specific user via WebSockets + FCM, and saves to DB."""
    if data is None:
        data = {}

    # Save to DB
    notif = Notification.objects.create(
        user=user,
        title=title,
        message=message,
        notification_type=notification_type,
        data=data
    )

    # Send via WS (Real-time popups while app is open)
    channel_layer = get_channel_layer()
    group_name = f"user_{user.id}"

    content = {
        "id": notif.id,
        "title": title,
        "message": message,
        "type": notification_type,
        "data": data,
        "created_at": str(notif.created_at)
    }

    async_to_sync(channel_layer.group_send)(
        group_name,
        {
            "type": "send_notification",
            "content": content
        }
    )

    # Send via FCM (reaches backgrounded/killed apps the WS above can't)
    send_push_to_user(
        user, title, message,
        data={**data, "type": notification_type, "notification_id": notif.id},
    )

def broadcast_driver_notification(title, message, notification_type, data=None):
    """Sends a notification to ALL online drivers via WebSockets + FCM (e.g. for new loads)."""
    if data is None:
        data = {}

    channel_layer = get_channel_layer()

    content = {
        "title": title,
        "message": message,
        "type": notification_type,
        "data": data
    }

    async_to_sync(channel_layer.group_send)(
        "drivers",
        {
            "type": "send_notification",
            "content": content
        }
    )

    # No per-user Notification row exists for broadcasts, so there's no
    # notification_id to attach -- just the type + whatever data was passed.
    from accounts.models import User
    drivers = User.objects.filter(role__in=[User.Role.DRIVER, User.Role.FLEET_OWNER])
    send_push_to_users(drivers, title, message, data={**data, "type": notification_type})


def send_bulk_notification(users, title, message, notification_type, data=None):
    """One notification to many users (announcements): saves a Notification
    row each, pushes it live to open apps, and sends one batched FCM push
    instead of a thread per user. Returns how many users it went to."""
    data = dict(data or {})
    users = list(users)
    if not users:
        return 0
    rows = Notification.objects.bulk_create([
        Notification(user=u, title=title, message=message,
                     notification_type=notification_type, data=data)
        for u in users
    ])
    channel_layer = get_channel_layer()
    for notif in rows:
        try:
            async_to_sync(channel_layer.group_send)(
                f"user_{notif.user_id}",
                {"type": "send_notification", "content": {
                    "id": notif.id, "title": title, "message": message,
                    "type": notification_type, "data": data,
                    "created_at": str(notif.created_at),
                }},
            )
        except Exception:
            pass  # an app that's closed gets the push below instead
    send_push_to_users(users, title, message, data={**data, "type": notification_type})
    return len(rows)
