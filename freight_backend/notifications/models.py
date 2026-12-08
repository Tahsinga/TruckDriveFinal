from django.db import models
from django.conf import settings

class Notification(models.Model):
    class NotificationType(models.TextChoices):
        LOAD_POSTED = "load_posted", "New Load Posted"
        BID_PLACED = "bid_placed", "New Bid Received"
        BID_ACCEPTED = "bid_accepted", "Bid Accepted"
        TRIP_STARTED = "trip_started", "Trip Started"
        TRIP_COMPLETED = "trip_completed", "Trip Completed"
        SYSTEM = "system", "System Notification"

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="notifications"
    )
    title = models.CharField(max_length=255)
    message = models.TextField()
    notification_type = models.CharField(
        max_length=50,
        choices=NotificationType.choices,
        default=NotificationType.SYSTEM
    )
    data = models.JSONField(default=dict, blank=True) # For extra info like load_id, bid_id
    is_read = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]

    def __str__(self):
        return f"{self.user.username} - {self.title}"


class DeviceToken(models.Model):
    class Platform(models.TextChoices):
        ANDROID = "android", "Android"
        IOS = "ios", "iOS"

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="device_tokens"
    )
    token = models.CharField(max_length=255, unique=True)
    platform = models.CharField(
        max_length=10,
        choices=Platform.choices,
        default=Platform.ANDROID
    )
    is_active = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)
    last_seen_at = models.DateTimeField(auto_now=True)

    def __str__(self):
        return f"{self.user.username} - {self.platform}"


class Announcement(models.Model):
    """A push notification an admin sent to a whole group from the dashboard
    (kept so the dashboard can show what was sent, to whom, and when)."""

    class Audience(models.TextChoices):
        DRIVERS = "drivers", "All drivers and fleet owners"
        SHIPPERS = "shippers", "All shippers"
        EVERYONE = "everyone", "Everyone"

    title = models.CharField(max_length=120)
    message = models.TextField(max_length=1000)
    audience = models.CharField(max_length=20, choices=Audience.choices)
    sent_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True,
        related_name="announcements_sent",
    )
    recipients = models.PositiveIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]

    def __str__(self):
        return f"{self.title} -> {self.audience}"
