from django.urls import path
from .views import (
	AdminChatsView, ChatRoomView, ContactsView, DeleteMessagesView,
	MarkReadView, MessagesView, SendMessageView,
)

urlpatterns = [
	path('chats', ChatRoomView.as_view(), name='chatRoom'),
	path('chats/<str:roomId>/messages', MessagesView.as_view(), name='messageList'),
	path('chats/<str:roomId>/messages/', MessagesView.as_view(), name='messageListSlash'),
	path('admin/chats', AdminChatsView.as_view(), name='adminChats'),
	path('chats/<str:roomId>/send', SendMessageView.as_view(), name='sendMessage'),
	path('chats/<str:roomId>/read', MarkReadView.as_view(), name='markRead'),
	path('chats/<str:roomId>/delete', DeleteMessagesView.as_view(), name='deleteMessages'),
	path('users/<int:userId>/chats', ChatRoomView.as_view(), name='chatRoomList'),
	path('users/<int:userId>/contacts', ContactsView.as_view(), name='userContacts'),
]
