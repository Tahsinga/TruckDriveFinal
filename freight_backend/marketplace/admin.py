from django.contrib import admin
from django.utils.html import format_html

from .models import (
    Bid, Load, LoadStop, LocationPing, Payment, ProofOfDelivery, Rating, Trip,
    Vehicle,
)


class LoadStopInline(admin.TabularInline):
    model = LoadStop
    extra = 0
    fields = ("sequence", "stop_type", "label", "lat", "lng", "status", "completed_at")
    readonly_fields = ("status", "completed_at")
    ordering = ("sequence",)


@admin.register(Load)
class LoadAdmin(admin.ModelAdmin):
    list_display = (
        "id", "title", "shipper", "origin", "destination",
        "is_multi_stop", "status", "created_at",
    )
    list_filter = ("status", "required_truck_type", "is_searching")
    search_fields = ("title", "origin", "destination", "shipper__username", "shipper__email")
    inlines = [LoadStopInline]

admin.site.register([
    Vehicle, Bid, Trip, LocationPing, ProofOfDelivery, Rating, Payment,
])