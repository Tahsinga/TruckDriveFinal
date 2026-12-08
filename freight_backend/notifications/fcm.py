"""
Centralized FCM push utility for TruckRequest.

Pushes are sent as data-only messages (no `notification:` block) so the
client's background handler decides whether to display anything -- this
lets the app skip showing a duplicate when the WebSocket channel already
delivered the same event live.

All sends happen in a background thread so they never block the
request/response cycle, mirroring config/emails.py's send_email_async.
For production scale, swap this for a Celery task instead of threading.Thread.

If FIREBASE_CREDENTIALS_PATH isn't configured (e.g. local dev), sends are
skipped with a logged warning instead of raising.
"""

import logging
import threading

from django.conf import settings

logger = logging.getLogger(__name__)

_firebase_app = None
_firebase_init_attempted = False


def _get_firebase_app():
    global _firebase_app, _firebase_init_attempted
    if _firebase_app is not None or _firebase_init_attempted:
        return _firebase_app

    _firebase_init_attempted = True
    credentials_path = getattr(settings, "FIREBASE_CREDENTIALS_PATH", None)
    if not credentials_path:
        logger.warning("FIREBASE_CREDENTIALS_PATH not set; FCM pushes are disabled.")
        return None

    import firebase_admin
    from firebase_admin import credentials

    try:
        cred = credentials.Certificate(credentials_path)
        _firebase_app = firebase_admin.initialize_app(cred)
    except Exception:
        logger.exception("Failed to initialize firebase_admin from %s", credentials_path)

    return _firebase_app


def _tokens_by_id_for(user_ids):
    from .models import DeviceToken

    return dict(
        DeviceToken.objects.filter(user_id__in=user_ids, is_active=True)
        .values_list("id", "token")
    )


def _send_multicast(tokens_by_id, title, body, data):
    app = _get_firebase_app()
    if not app or not tokens_by_id:
        return

    from firebase_admin import messaging
    from .models import DeviceToken

    str_data = {str(k): str(v) for k, v in (data or {}).items()}
    str_data["title"] = title
    str_data["body"] = body

    token_ids = list(tokens_by_id.keys())
    tokens = list(tokens_by_id.values())

    # FCM multicast tops out at 500 tokens per call.
    for offset in range(0, len(tokens), 500):
        batch_ids = token_ids[offset:offset + 500]
        batch_tokens = tokens[offset:offset + 500]

        message = messaging.MulticastMessage(
            data=str_data,
            tokens=batch_tokens,
            android=messaging.AndroidConfig(priority="high"),
        )
        try:
            response = messaging.send_each_for_multicast(message, app=app)
        except Exception:
            logger.exception("FCM multicast send failed")
            continue

        stale_ids = []
        for token_id, result in zip(batch_ids, response.responses):
            if result.success:
                continue
            error_code = getattr(result.exception, "code", None)
            if error_code in ("NOT_FOUND", "UNREGISTERED", "INVALID_ARGUMENT"):
                stale_ids.append(token_id)
            else:
                logger.warning("FCM send failed for token id %s: %s", token_id, result.exception)

        if stale_ids:
            DeviceToken.objects.filter(id__in=stale_ids).update(is_active=False)


def send_push_to_user_ids(user_ids, title, body, data=None):
    """Fire-and-forget push to every active device of the given user ids.

    Takes plain ids (not model instances) so it's safe to call from an
    async context (e.g. a Channels consumer) without touching the ORM
    on the calling thread -- all DB access happens inside the spawned thread.
    """
    user_ids = [uid for uid in user_ids if uid is not None]
    if not user_ids:
        return

    def _send():
        try:
            tokens_by_id = _tokens_by_id_for(user_ids)
            _send_multicast(tokens_by_id, title, body, data)
        except Exception:
            logger.exception("Failed to send push to user ids %s", user_ids)

    threading.Thread(target=_send).start()


def send_push_to_users(users, title, body, data=None):
    """Fire-and-forget push to every active device of the given User instances."""
    send_push_to_user_ids([u.id for u in users if u is not None], title, body, data)


def send_push_to_user(user, title, body, data=None):
    send_push_to_users([user], title, body, data)
