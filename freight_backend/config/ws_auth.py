from urllib.parse import parse_qs

from channels.db import database_sync_to_async
from channels.auth import AuthMiddlewareStack
from rest_framework_simplejwt.authentication import JWTAuthentication


class JwtQueryAuthMiddleware:
    """Authenticate websocket users from JWT passed as query param token.

    This keeps session auth support from AuthMiddlewareStack while enabling
    Flutter clients that use bearer JWTs for REST.
    """

    def __init__(self, inner):
        self.inner = inner

    async def __call__(self, scope, receive, send):
        user = scope.get("user")
        if user is not None and user.is_authenticated:
            return await self.inner(scope, receive, send)

        token = self._extract_token(scope)
        if token:
            scope["user"] = await self._get_user_from_token(token)
        else:
            scope["user"] = self._anonymous_user()

        return await self.inner(scope, receive, send)

    def _extract_token(self, scope):
        query_string = (scope.get("query_string") or b"").decode()
        params = parse_qs(query_string)
        query_token = params.get("token", [None])[0]
        if query_token:
            return query_token

        headers = dict(scope.get("headers") or [])
        auth_header = headers.get(b"authorization")
        if not auth_header:
            return None

        try:
            value = auth_header.decode()
        except Exception:
            return None

        prefix = "Bearer "
        if value.startswith(prefix):
            return value[len(prefix):].strip()

        return None

    @database_sync_to_async
    def _get_user_from_token(self, token):
        jwt_auth = JWTAuthentication()
        try:
            validated_token = jwt_auth.get_validated_token(token)
            return jwt_auth.get_user(validated_token)
        except Exception:
            return self._anonymous_user()

    def _anonymous_user(self):
        from django.contrib.auth.models import AnonymousUser

        return AnonymousUser()


def JwtAuthMiddlewareStack(inner):
    return AuthMiddlewareStack(JwtQueryAuthMiddleware(inner))
