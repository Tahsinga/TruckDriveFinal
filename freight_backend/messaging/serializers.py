from rest_framework import serializers
from .models import ChatRoom, ChatMessage
from accounts.serializers import UserSerializer


class ContactSerializer(serializers.Serializer):
	user = UserSerializer()
	room_id = serializers.CharField(allow_null=True, required=False)
	room_name = serializers.CharField(allow_null=True, required=False)
	last_activity_at = serializers.DateTimeField(allow_null=True, required=False)
	source = serializers.CharField()

class ChatRoomSerializer(serializers.ModelSerializer):
	member = UserSerializer(many=True, read_only=True)
	members = serializers.ListField(write_only=True)

	def create(self, validatedData):
		memberObject = validatedData.pop('members')
		chatRoom = ChatRoom.objects.create(**validatedData)
		chatRoom.member.set(memberObject)
		return chatRoom

	class Meta:
		model = ChatRoom
		exclude = ['id']

class ChatMessageSerializer(serializers.ModelSerializer):
	userName = serializers.SerializerMethodField()
	username = serializers.SerializerMethodField()
	created_at = serializers.DateTimeField(source='timestamp', read_only=True)
	userImage = serializers.SerializerMethodField()
	room_id = serializers.SerializerMethodField()
	# Same id the sender's app uses, plus ticks.
	key = serializers.CharField(read_only=True)

	class Meta:
		model = ChatMessage
		fields = [
			'id',
			'key',
			'client_id',
			'delivered_at',
			'read_at',
			'deleted_at',
			'is_important',
			'room_id',
			'user',
			'message',
			'timestamp',
			'created_at',
			'userName',
			'username',
			'userImage',
		]

	def get_userName(self, Obj):
		if Obj.user is None:
			return 'Unknown'
		full_name = f"{Obj.user.first_name} {Obj.user.last_name}".strip()
		return full_name or Obj.user.username

	def get_username(self, Obj):
		return Obj.user.username if Obj.user else 'unknown'

	def get_userImage(self, Obj):
		return None

	def get_room_id(self, Obj):
		return Obj.chat.roomId if Obj.chat else None
