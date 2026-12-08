import json
from channels.generic.websocket import AsyncWebsocketConsumer
from channels.db import database_sync_to_async

class NotificationConsumer(AsyncWebsocketConsumer):
    async def connect(self):
        self.user = self.scope["user"]
        if self.user.is_authenticated:
            self.group_name = f"user_{self.user.id}"
            await self.channel_layer.group_add(self.group_name, self.channel_name)

            # Drivers join a special group for new loads
            if hasattr(self.user, 'role') and self.user.role in ['driver', 'fleet_owner']:
                await self.channel_layer.group_add("drivers", self.channel_name)

            await self.accept()
        else:
            await self.close()

    async def disconnect(self, close_code):
        if self.user.is_authenticated:
            await self.channel_layer.group_discard(self.group_name, self.channel_name)
            if hasattr(self.user, 'role') and self.user.role in ['driver', 'fleet_owner']:
                await self.channel_layer.group_discard("drivers", self.channel_name)

    async def send_notification(self, event):
        await self.send(text_data=json.dumps(event["content"]))
