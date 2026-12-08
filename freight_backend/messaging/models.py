from django.db import models
from shortuuidfield import ShortUUIDField
from accounts.models import User

class ChatRoom(models.Model):
	roomId = ShortUUIDField()
	type = models.CharField(max_length=10, default='DM')
	member = models.ManyToManyField(User)
	name = models.CharField(max_length=20, null=True, blank=True)

	def __str__(self):
		return self.roomId + ' -> ' + str(self.name)

class ChatMessage(models.Model):
	chat = models.ForeignKey(ChatRoom, on_delete=models.SET_NULL, null=True)
	user = models.ForeignKey(User, on_delete=models.SET_NULL, null=True)
	message = models.CharField(max_length=1200)
	timestamp = models.DateTimeField(auto_now_add=True)
	# The sender's own id for the message, so their app can match the saved
	# copy (and its ticks) to the bubble it already shows.
	client_id = models.CharField(max_length=64, blank=True, default="", db_index=True)
	# Ticks: reached the other person's app / they opened the chat.
	delivered_at = models.DateTimeField(null=True, blank=True)
	read_at = models.DateTimeField(null=True, blank=True)
	# "Delete for everyone": the text is wiped and both sides see a
	# "This message was deleted" placeholder.
	deleted_at = models.DateTimeField(null=True, blank=True)
	# "Delete for me": hidden only for these people.
	hidden_for = models.ManyToManyField(User, related_name="hidden_chat_messages", blank=True)
	# Sent by an admin: the phone shows an IMPORTANT banner and uses the
	# high-priority notification channel.
	is_important = models.BooleanField(default=False)

	def __str__(self):
		return self.message

	@property
	def key(self):
		"""Stable id both apps use for this message."""
		return self.client_id or f"srv-{self.pk}"


class OnlineUser(models.Model):
	user = models.ForeignKey(User, on_delete=models.CASCADE)
	last_seen = models.DateTimeField(auto_now=True)

	def __str__(self):
		return f"Online: {self.user.username}"
