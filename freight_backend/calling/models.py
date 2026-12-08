import uuid
from django.conf import settings
from django.db import models


class CallSession(models.Model):
	class CallType(models.TextChoices):
		AUDIO = "audio", "Audio"
		VIDEO = "video", "Video"

	class Status(models.TextChoices):
		INITIATED = "initiated", "Initiated"
		RINGING = "ringing", "Ringing"
		ACCEPTED = "accepted", "Accepted"
		REJECTED = "rejected", "Rejected"
		MISSED = "missed", "Missed"
		ENDED = "ended", "Ended"
		FAILED = "failed", "Failed"

	call_id = models.UUIDField(default=uuid.uuid4, unique=True, editable=False)
	caller = models.ForeignKey(
		settings.AUTH_USER_MODEL,
		on_delete=models.CASCADE,
		related_name="outgoing_call_sessions",
	)
	callee = models.ForeignKey(
		settings.AUTH_USER_MODEL,
		on_delete=models.CASCADE,
		related_name="incoming_call_sessions",
	)
	call_type = models.CharField(
		max_length=10, choices=CallType.choices, default=CallType.AUDIO
	)
	status = models.CharField(
		max_length=12, choices=Status.choices, default=Status.INITIATED
	)
	started_at = models.DateTimeField(null=True, blank=True)
	ended_at = models.DateTimeField(null=True, blank=True)
	ended_by = models.ForeignKey(
		settings.AUTH_USER_MODEL,
		on_delete=models.SET_NULL,
		null=True,
		blank=True,
		related_name="ended_call_sessions",
	)
	created_at = models.DateTimeField(auto_now_add=True)
	updated_at = models.DateTimeField(auto_now=True)

	class Meta:
		ordering = ["-created_at"]
		indexes = [
			models.Index(fields=["caller", "status"]),
			models.Index(fields=["callee", "status"]),
			models.Index(fields=["created_at"]),
		]

	def __str__(self):
		return f"{self.call_id} | {self.caller_id} -> {self.callee_id} ({self.status})"


class CallEvent(models.Model):
	class EventType(models.TextChoices):
		CALL_INVITE = "call_invite", "Call invite"
		CALL_RINGING = "call_ringing", "Call ringing"
		CALL_ACCEPT = "call_accept", "Call accept"
		CALL_REJECT = "call_reject", "Call reject"
		WEBRTC_OFFER = "webrtc_offer", "WebRTC offer"
		WEBRTC_ANSWER = "webrtc_answer", "WebRTC answer"
		WEBRTC_ICE = "webrtc_ice", "WebRTC ICE"
		CALL_END = "call_end", "Call end"

	session = models.ForeignKey(
		CallSession, on_delete=models.CASCADE, related_name="events"
	)
	event_type = models.CharField(max_length=20, choices=EventType.choices)
	from_user = models.ForeignKey(
		settings.AUTH_USER_MODEL,
		on_delete=models.SET_NULL,
		null=True,
		blank=True,
		related_name="call_events_sent",
	)
	to_user = models.ForeignKey(
		settings.AUTH_USER_MODEL,
		on_delete=models.SET_NULL,
		null=True,
		blank=True,
		related_name="call_events_received",
	)
	payload = models.JSONField(default=dict, blank=True)
	created_at = models.DateTimeField(auto_now_add=True)

	class Meta:
		ordering = ["created_at"]
		indexes = [
			models.Index(fields=["session", "created_at"]),
			models.Index(fields=["event_type"]),
		]

	def __str__(self):
		return f"{self.event_type} ({self.session_id})"
