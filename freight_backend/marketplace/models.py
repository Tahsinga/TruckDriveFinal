import secrets

from django.conf import settings
from django.db import models

# Excludes 0/O and 1/I so a customer reading a code off a screen or hearing
# it read aloud can't confuse characters.
_TRACKING_CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"


def generate_tracking_code():
    return "".join(secrets.choice(_TRACKING_CODE_ALPHABET) for _ in range(8))

User = settings.AUTH_USER_MODEL


class TruckType(models.TextChoices):
    # Keep in step with the app (lib/core/truck_types.dart) and TRUCK_TYPES in
    # accounts/templates/dashboard.html.
    FLATBED = "flatbed", "Flatbed"
    DROPSIDE = "dropside", "Drop-side"
    BOX = "box", "Box / Closed body"
    CURTAIN = "curtain", "Curtain-sider"
    REFRIGERATED = "refrigerated", "Refrigerated"
    FURNITURE_VAN = "furniture_van", "Furniture / Removals truck"
    BAKKIE = "bakkie", "Bakkie / Pickup"
    PANEL_VAN = "panel_van", "Panel van"
    LIGHT_TRUCK = "light_truck", "Light truck (2 to 5 t)"
    TRIAXLE = "triaxle", "Tri-axle trailer"
    SUPERLINK = "superlink", "Superlink / Interlink"
    SKELETAL = "skeletal", "Container carrier (skeletal)"
    SIDE_LOADER = "side_loader", "Container side loader"
    HORSE_ONLY = "horse_only", "Horse only (no trailer)"
    TIPPER = "tipper", "Tipper"
    SIDE_TIPPER = "side_tipper", "Side tipper"
    BOTTOM_DUMPER = "bottom_dumper", "Bottom dumper"
    GRAIN_TRAILER = "grain_trailer", "Grain trailer"
    WALKING_FLOOR = "walking_floor", "Walking floor"
    CEMENT_BULKER = "cement_bulker", "Cement / Powder bulker"
    TANKER = "tanker", "Tanker"
    FUEL_TANKER = "fuel_tanker", "Fuel tanker"
    GAS_TANKER = "gas_tanker", "Gas tanker"
    WATER_TANKER = "water_tanker", "Water bowser"
    MILK_TANKER = "milk_tanker", "Milk / Food tanker"
    CHEMICAL_TANKER = "chemical_tanker", "Chemical tanker"
    BITUMEN_TANKER = "bitumen_tanker", "Bitumen tanker"
    LOWBED = "lowbed", "Lowbed"
    STEP_DECK = "step_deck", "Step-deck"
    EXTENDABLE = "extendable", "Extendable trailer"
    CRANE_TRUCK = "crane_truck", "Crane truck"
    LIVESTOCK = "livestock", "Livestock / Cattle truck"
    CAR_CARRIER = "car_carrier", "Car carrier"
    LOGGING = "logging", "Logging / Timber truck"
    CONCRETE_MIXER = "concrete_mixer", "Concrete mixer"
    TOW_TRUCK = "tow_truck", "Tow / Recovery truck"
    WASTE_TRUCK = "waste_truck", "Waste / Skip truck"


class Vehicle(models.Model):
    owner = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name="vehicles"
    )
    truck_type = models.CharField(max_length=20, choices=TruckType.choices)
    plate_number = models.CharField(max_length=20, unique=True)
    capacity_tonnes = models.DecimalField(max_digits=6, decimal_places=2)
    make_model = models.CharField(max_length=80, blank=True)
    year = models.PositiveIntegerField(null=True, blank=True)
    image = models.ImageField(upload_to="vehicles/", null=True, blank=True)
    is_active = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"{self.plate_number} ({self.get_truck_type_display()})"


class Load(models.Model):
    class Status(models.TextChoices):
        OPEN = "open", "Open for bids"
        ASSIGNED = "assigned", "Assigned"
        IN_TRANSIT = "in_transit", "In transit"
        DELIVERED = "delivered", "Delivered"
        CANCELLED = "cancelled", "Cancelled"

    shipper = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name="loads"
    )
    title = models.CharField(max_length=140)
    cargo_type = models.CharField(max_length=80)
    # kg, not tonnes -- max_digits=9 covers up to 9,999,999.99 kg.
    weight_kg = models.DecimalField(max_digits=9, decimal_places=2)
    required_truck_type = models.CharField(
        max_length=20, choices=TruckType.choices
    )

    origin = models.CharField(max_length=160)
    origin_lat = models.FloatField(null=True, blank=True)
    origin_lng = models.FloatField(null=True, blank=True)
    destination = models.CharField(max_length=160)
    dest_lat = models.FloatField(null=True, blank=True)
    dest_lng = models.FloatField(null=True, blank=True)

    pickup_date = models.DateField()
    budget = models.DecimalField(
        max_digits=12, decimal_places=2, null=True, blank=True,
        help_text="Optional reference budget; drivers still bid freely.",
    )
    # When true the shipper has actively requested carriers (visible to drivers)
    is_searching = models.BooleanField(default=False)
    description = models.TextField(blank=True)
    image = models.ImageField(upload_to="loads/", null=True, blank=True)
    status = models.CharField(
        max_length=20, choices=Status.choices, default=Status.OPEN
    )
    estimated_distance_km = models.DecimalField(
        max_digits=10, decimal_places=2, null=True, blank=True
    )
    estimated_duration_hours = models.DecimalField(
        max_digits=10, decimal_places=2, null=True, blank=True
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]

    @property
    def bid_count(self):
        return self.bids.count()

    @property
    def is_multi_stop(self):
        return self.stops.count() > 2

    def __str__(self):
        return f"{self.title} | {self.origin} -> {self.destination}"


class LoadStop(models.Model):
    """One waypoint on a load's route. `origin`/`destination` on Load stay
    as a quick summary (first pickup / last dropoff) so every existing
    display, map marker and filter that reads those two fields keeps
    working unchanged -- stops are the detailed itinerary underneath.
    """

    class StopType(models.TextChoices):
        PICKUP = "pickup", "Pickup"
        DROPOFF = "dropoff", "Drop-off"

    class Status(models.TextChoices):
        PENDING = "pending", "Pending"
        COMPLETED = "completed", "Completed"

    load = models.ForeignKey(Load, on_delete=models.CASCADE, related_name="stops")
    sequence = models.PositiveSmallIntegerField(help_text="Order along the route, 0-based.")
    stop_type = models.CharField(max_length=10, choices=StopType.choices)
    label = models.CharField(max_length=160)
    lat = models.FloatField(null=True, blank=True)
    lng = models.FloatField(null=True, blank=True)
    contact_name = models.CharField(max_length=120, blank=True)
    contact_phone = models.CharField(max_length=30, blank=True)
    notes = models.CharField(max_length=240, blank=True)
    status = models.CharField(
        max_length=10, choices=Status.choices, default=Status.PENDING
    )
    completed_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["load", "sequence"]
        constraints = [
            models.UniqueConstraint(
                fields=["load", "sequence"], name="unique_load_stop_sequence"
            )
        ]

    def __str__(self):
        return f"Load {self.load_id} stop #{self.sequence} ({self.stop_type}): {self.label}"


class Bid(models.Model):
    """A driver's offer on a load — this is what makes the platform
    inDrive-style: drivers name their own price and compete."""

    class Status(models.TextChoices):
        PENDING = "pending", "Pending"
        ACCEPTED = "accepted", "Accepted"
        REJECTED = "rejected", "Rejected"
        WITHDRAWN = "withdrawn", "Withdrawn"

    load = models.ForeignKey(
        Load, on_delete=models.CASCADE, related_name="bids"
    )
    driver = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name="bids"
    )
    vehicle = models.ForeignKey(
        Vehicle, on_delete=models.SET_NULL, null=True, blank=True,
        related_name="bids",
    )
    price = models.DecimalField(max_digits=12, decimal_places=2)
    eta_hours = models.PositiveIntegerField(
        help_text="Estimated hours to complete delivery."
    )
    note = models.CharField(max_length=240, blank=True)
    status = models.CharField(
        max_length=20, choices=Status.choices, default=Status.PENDING
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["price", "created_at"]
        unique_together = ("load", "driver")

    def __str__(self):
        return f"{self.driver} bids {self.price} on {self.load_id}"

class Trip(models.Model):
    class Status(models.TextChoices):
        ASSIGNED = "assigned", "Assigned"
        PICKED_UP = "picked_up", "Picked up"
        IN_TRANSIT = "in_transit", "In transit"
        DELIVERED = "delivered", "Delivered"
        COMPLETED = "completed", "Completed"
        CANCELLED = "cancelled", "Cancelled"

    load = models.OneToOneField(
        Load, on_delete=models.CASCADE, related_name="trip"
    )
    bid = models.OneToOneField(
        Bid, on_delete=models.CASCADE, related_name="trip"
    )
    driver = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name="trips"
    )
    status = models.CharField(
        max_length=20, choices=Status.choices, default=Status.ASSIGNED
    )
    current_lat = models.FloatField(null=True, blank=True)
    current_lng = models.FloatField(null=True, blank=True)
    started_at = models.DateTimeField(null=True, blank=True)
    delivered_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    # Public, no-login shareable reference (e.g. for a customer who doesn't
    # have the app) -- auto-generated on first save, never user-supplied.
    tracking_code = models.CharField(max_length=12, unique=True, db_index=True, blank=True)

    def save(self, *args, **kwargs):
        if not self.tracking_code:
            code = generate_tracking_code()
            while Trip.objects.filter(tracking_code=code).exists():
                code = generate_tracking_code()
            self.tracking_code = code
        super().save(*args, **kwargs)

    def __str__(self):
        return f"Trip {self.id} for load {self.load_id} ({self.status})"


class LocationPing(models.Model):
    """Append-only GPS breadcrumb history for a trip."""

    trip = models.ForeignKey(
        Trip, on_delete=models.CASCADE, related_name="pings"
    )
    lat = models.FloatField()
    lng = models.FloatField()
    timestamp = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["timestamp"]


class ProofOfDelivery(models.Model):
    trip = models.OneToOneField(
        Trip, on_delete=models.CASCADE, related_name="pod"
    )
    photo = models.ImageField(upload_to="pod/", null=True, blank=True)
    signature = models.ImageField(upload_to="signatures/", null=True, blank=True)
    received_by = models.CharField(max_length=120, blank=True)
    notes = models.TextField(blank=True)
    created_at = models.DateTimeField(auto_now_add=True)


class Rating(models.Model):
    trip = models.ForeignKey(
        Trip, on_delete=models.CASCADE, related_name="ratings"
    )
    rater = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name="ratings_given"
    )
    ratee = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name="ratings_received"
    )
    score = models.PositiveSmallIntegerField()  # 1..5
    comment = models.CharField(max_length=240, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        unique_together = ("trip", "rater")


class Payment(models.Model):
    class Status(models.TextChoices):
        PENDING = "pending", "Pending"
        ESCROW = "escrow", "Held in escrow"
        RELEASED = "released", "Released"
        REFUNDED = "refunded", "Refunded"

    class Method(models.TextChoices):
        ECOCASH = "ecocash", "EcoCash"
        ONEMONEY = "onemoney", "OneMoney"
        CARD = "card", "Card"
        CASH = "cash", "Cash"

    trip = models.OneToOneField(
        Trip, on_delete=models.CASCADE, related_name="payment"
    )
    amount = models.DecimalField(max_digits=12, decimal_places=2)
    method = models.CharField(max_length=20, choices=Method.choices)
    status = models.CharField(
        max_length=20, choices=Status.choices, default=Status.PENDING
    )
    reference = models.CharField(max_length=80, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)


class SystemConfiguration(models.Model):
    """Global app settings that can be updated by admins."""

    fuel_price_usd = models.DecimalField(
        max_digits=5, decimal_places=2, default=1.65,
        help_text="Current price of Diesel per litre in USD."
    )
    avg_fuel_consumption_l_km = models.DecimalField(
        max_digits=5, decimal_places=2, default=0.35,
        help_text="Average truck fuel consumption (Litre per KM)."
    )
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = "System Configuration"
        verbose_name_plural = "System Configuration"

    def __str__(self):
        return f"Fuel: ${self.fuel_price_usd} | Cons: {self.avg_fuel_consumption_l_km}L/km"

    @classmethod
    def get_settings(cls):
        obj, created = cls.objects.get_or_create(pk=1)
        return obj
