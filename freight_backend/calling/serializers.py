from django.contrib.auth import get_user_model
from rest_framework import serializers

from accounts.serializers import UserSerializer
from .models import CallEvent, CallSession

User = get_user_model()


class CallEventSerializer(serializers.ModelSerializer):
	from_user = UserSerializer(read_only=True)
	to_user = UserSerializer(read_only=True)
	from_user_id = serializers.PrimaryKeyRelatedField(
		source="from_user",
		queryset=User.objects.all(),
		write_only=True,
		required=False,
		allow_null=True,
	)
	to_user_id = serializers.PrimaryKeyRelatedField(
		source="to_user",
		queryset=User.objects.all(),
		write_only=True,
		required=False,
		allow_null=True,
	)

	class Meta:
		model = CallEvent
		fields = (
			"id",
			"session",
			"event_type",
			"from_user",
			"to_user",
			"from_user_id",
			"to_user_id",
			"payload",
			"created_at",
		)
		read_only_fields = ("id", "created_at")


class CallSessionSerializer(serializers.ModelSerializer):
	caller = UserSerializer(read_only=True)
	callee = UserSerializer(read_only=True)
	ended_by = UserSerializer(read_only=True)
	caller_id = serializers.PrimaryKeyRelatedField(
		source="caller", queryset=User.objects.all(), write_only=True
	)
	callee_id = serializers.PrimaryKeyRelatedField(
		source="callee", queryset=User.objects.all(), write_only=True
	)
	ended_by_id = serializers.PrimaryKeyRelatedField(
		source="ended_by",
		queryset=User.objects.all(),
		write_only=True,
		required=False,
		allow_null=True,
	)

	class Meta:
		model = CallSession
		fields = (
			"id",
			"call_id",
			"caller",
			"callee",
			"ended_by",
			"caller_id",
			"callee_id",
			"ended_by_id",
			"call_type",
			"status",
			"started_at",
			"ended_at",
			"created_at",
			"updated_at",
		)
		read_only_fields = ("id", "call_id", "created_at", "updated_at")

	def validate(self, attrs):
		caller = attrs.get("caller") or getattr(self.instance, "caller", None)
		callee = attrs.get("callee") or getattr(self.instance, "callee", None)
		if caller and callee and caller == callee:
			raise serializers.ValidationError("Caller and callee must be different users.")
		return attrs
