from django.urls import re_path
from . import consumers

websocket_urlpatterns = [
	re_path(
		r'ws/users/(?P<userId>\w+)/call/$',
		consumers.CallConsumer.as_asgi()
	),
]
