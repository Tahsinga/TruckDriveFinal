import os

from django.db.models import Q
from django.utils import timezone
from rest_framework import permissions, status, viewsets
from rest_framework.decorators import action
from rest_framework.exceptions import PermissionDenied
from rest_framework.response import Response
from rest_framework.views import APIView

from .models import CallEvent, CallSession
from .serializers import CallEventSerializer, CallSessionSerializer


class CallSessionViewSet(viewsets.ModelViewSet):
	serializer_class = CallSessionSerializer
	permission_classes = [permissions.IsAuthenticated]

	def get_queryset(self):
		user = self.request.user
		qs = CallSession.objects.filter(Q(caller=user) | Q(callee=user)).select_related(
			"caller", "callee", "ended_by"
		)
		status_value = self.request.query_params.get("status")
		if status_value:
			qs = qs.filter(status=status_value)
		call_type = self.request.query_params.get("call_type")
		if call_type:
			qs = qs.filter(call_type=call_type)
		return qs
	def perform_create(self, serializer):
		caller = serializer.validated_data.get("caller")
		if caller and caller != self.request.user:
			raise PermissionDenied("You can only create calls as yourself.")
		serializer.save(caller=self.request.user)

	def perform_update(self, serializer):
		instance = self.get_object()
		user = self.request.user
		if instance.caller != user and instance.callee != user:
			raise PermissionDenied("You do not have permission to modify this call.")
		serializer.save()

	def _ensure_participant(self, session):
		user = self.request.user
		if session.caller != user and session.callee != user:
			raise PermissionDenied("You do not have permission to modify this call.")

	@action(detail=True, methods=["post"])
	def accept(self, request, pk=None):
		session = self.get_object()
		self._ensure_participant(session)
		session.status = CallSession.Status.ACCEPTED
		session.started_at = session.started_at or timezone.now()
		session.save(update_fields=["status", "started_at", "updated_at"])
		return Response(self.get_serializer(session).data, status=status.HTTP_200_OK)

	@action(detail=True, methods=["post"])
	def reject(self, request, pk=None):
		session = self.get_object()
		self._ensure_participant(session)
		session.status = CallSession.Status.REJECTED
		session.ended_at = timezone.now()
		session.ended_by = request.user
		session.save(update_fields=["status", "ended_at", "ended_by", "updated_at"])
		return Response(self.get_serializer(session).data, status=status.HTTP_200_OK)

	@action(detail=True, methods=["post"])
	def end(self, request, pk=None):
		session = self.get_object()
		self._ensure_participant(session)
		session.status = CallSession.Status.ENDED
		session.ended_at = timezone.now()
		session.ended_by = request.user
		session.save(update_fields=["status", "ended_at", "ended_by", "updated_at"])
		return Response(self.get_serializer(session).data, status=status.HTTP_200_OK)


class CallEventViewSet(viewsets.ModelViewSet):
	serializer_class = CallEventSerializer
	permission_classes = [permissions.IsAuthenticated]

	def get_queryset(self):
		user = self.request.user
		qs = CallEvent.objects.filter(
			Q(session__caller=user) | Q(session__callee=user)
		).select_related("session", "from_user", "to_user")
		session_id = self.request.query_params.get("session")
		if session_id:
			qs = qs.filter(session_id=session_id)
		return qs

	def perform_create(self, serializer):
		session = serializer.validated_data["session"]
		user = self.request.user
		if session.caller != user and session.callee != user:
			raise PermissionDenied(
				"You can only add events to your own call sessions."
			)
		serializer.save(from_user=user)


class IceServersView(APIView):
    """ICE servers for WebRTC calls (GET /api/calling/ice-servers/).

    STUN alone only connects phones whose networks allow a direct link
    (often the same Wi-Fi). Calls over mobile data / strict NATs need a TURN
    relay, configured with environment variables so no app rebuild is needed:

        WEBRTC_STUN_URLS   comma-separated (default: Google's public STUN)
        WEBRTC_TURN_URLS   e.g. "turn:turn.example.com:3478,turns:turn.example.com:5349"
        WEBRTC_TURN_USERNAME
        WEBRTC_TURN_CREDENTIAL
    """

    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        def split(name, default=""):
            return [u.strip() for u in os.environ.get(name, default).split(",") if u.strip()]

        servers = []
        stun = split("WEBRTC_STUN_URLS", "stun:stun.l.google.com:19302,stun:stun1.l.google.com:19302")
        if stun:
            servers.append({"urls": stun})
        turn = split("WEBRTC_TURN_URLS")
        if turn:
            servers.append({
                "urls": turn,
                "username": os.environ.get("WEBRTC_TURN_USERNAME", ""),
                "credential": os.environ.get("WEBRTC_TURN_CREDENTIAL", ""),
            })
        return Response({"iceServers": servers, "hasTurn": bool(turn)})
