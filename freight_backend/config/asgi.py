# asgi.py

import os
from django.conf import settings
from django.core.asgi import get_asgi_application
from channels.routing import ProtocolTypeRouter, URLRouter

os.environ.setdefault('DJANGO_SETTINGS_MODULE', 'config.settings')

django_asgi_app = get_asgi_application()

from config.ws_auth import JwtAuthMiddlewareStack
from messaging.routing import websocket_urlpatterns as messaging_websocket_urlpatterns  # import AFTER get_asgi_application()
from calling.routing import websocket_urlpatterns as calling_websocket_urlpatterns
from marketplace.routing import websocket_urlpatterns as marketplace_websocket_urlpatterns
from notifications.routing import websocket_urlpatterns as notifications_websocket_urlpatterns

websocket_urlpatterns = (
    messaging_websocket_urlpatterns
    + calling_websocket_urlpatterns
    + marketplace_websocket_urlpatterns
    + notifications_websocket_urlpatterns
)
application = ProtocolTypeRouter({
    "http": django_asgi_app,
    # Native mobile websocket clients may not send browser-style Origin headers.
    # JWT auth and in-consumer trip membership checks still protect access.
    "websocket": JwtAuthMiddlewareStack(URLRouter(websocket_urlpatterns)),
})