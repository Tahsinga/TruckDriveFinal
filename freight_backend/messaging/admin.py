from django.contrib import admin
from .models import ChatMessage,ChatRoom


@admin.register(ChatRoom)
class ChatRoomAdmin(admin.ModelAdmin):
    list_display = ("roomId", "type", "name")
    list_filter = ("type",)
    search_fields = ("name",)

@admin.register(ChatMessage)
class ChatMessageAdmin(admin.ModelAdmin):
    list_display = ("id", "user", "chat", "message", "timestamp")
    fieldsets = (
        ("Info", {"fields": ("is_group", "group_name")}),
        ("Participants", {"fields": ("participants",)}),
        ("Timestamps", {"fields": ("created_at", "updated_at")}),
    )

