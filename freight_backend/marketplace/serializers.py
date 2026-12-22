import json

from rest_framework import serializers

from accounts.serializers import UserSerializer

from .models import (
    Bid, Load, LoadStop, LocationPing, Payment, ProofOfDelivery, Rating, Trip,
    Vehicle, SystemConfiguration,
)


class LoadStopSerializer(serializers.ModelSerializer):
    class Meta:
        model = LoadStop
        fields = (
            "id", "sequence", "stop_type", "label", "lat", "lng",
            "contact_name", "contact_phone", "notes", "status", "completed_at",
        )
        # sequence is derived from the stop's position in the `stops` array
        # on write (see LoadSerializer._sync_stops), not client-supplied.
        read_only_fields = ("sequence", "status", "completed_at")


class VehicleSerializer(serializers.ModelSerializer):
    # Who the truck belongs to. Drivers always own what they add; an admin
    # (dashboard) picks the driver/fleet owner it's registered to.
    owner = serializers.PrimaryKeyRelatedField(
        queryset=Vehicle._meta.get_field("owner").related_model.objects.all(),
        required=False,
    )
    owner_detail = UserSerializer(source="owner", read_only=True)

    class Meta:
        model = Vehicle
        fields = (
            "id", "owner", "owner_detail", "truck_type", "plate_number",
            "capacity_tonnes", "make_model", "year", "image", "is_active",
            "created_at",
        )
        read_only_fields = ("created_at",)

    def _is_admin(self):
        user = self.context["request"].user
        return getattr(user, "role", "") == "admin"

    def validate_owner(self, owner):
        if not self._is_admin():
            # Only admins may choose (or change) the owner.
            return self.context["request"].user
        if owner.role not in ("driver", "fleet_owner"):
            raise serializers.ValidationError("Choose a driver or fleet owner.")
        return owner

    def validate_plate_number(self, value):
        return (value or "").strip().upper()

    def validate(self, attrs):
        if self.instance is None and self._is_admin() and not attrs.get("owner"):
            raise serializers.ValidationError({"owner": "Choose who this truck belongs to."})
        if not self._is_admin():
            attrs.pop("owner", None)
        return attrs

    def create(self, validated_data):
        if not self._is_admin() or "owner" not in validated_data:
            validated_data["owner"] = self.context["request"].user
        return super().create(validated_data)


class BidSerializer(serializers.ModelSerializer):
    driver_detail = UserSerializer(source="driver", read_only=True)
    vehicle_detail = VehicleSerializer(source="vehicle", read_only=True)
    driver_location = serializers.SerializerMethodField()

    class Meta:
        model = Bid
        fields = (
            "id", "load", "driver", "driver_detail", "vehicle",
            "vehicle_detail", "price", "eta_hours", "note", "status",
            "created_at", "driver_location",
        )
        read_only_fields = ("driver", "status", "created_at")

    def get_driver_location(self, bid):
        """The bidding driver's last live position (while they're online),
        and how far that is from the load's pickup, so the shipper can see
        where each offer is coming from. None if the driver isn't sharing."""
        # Imported here: views imports this module.
        from .views import _DRIVER_PRESENCE, _distance_km, live_driver_presence

        row = _DRIVER_PRESENCE.get(bid.driver_id)
        if not live_driver_presence(row):
            return None
        data = {
            "lat": row["lat"],
            "lng": row["lng"],
            "updated_at": row["updated_at"].isoformat() if row.get("updated_at") else None,
            "distance_to_pickup_km": None,
        }
        load = bid.load
        if load.origin_lat is not None and load.origin_lng is not None:
            data["distance_to_pickup_km"] = round(
                _distance_km(row["lat"], row["lng"], load.origin_lat, load.origin_lng), 2
            )
        return data

    def create(self, validated_data):
        print(validated_data)
        validated_data["driver"] = self.context["request"].user
        return super().create(validated_data)


class LoadSerializer(serializers.ModelSerializer):
    shipper_detail = UserSerializer(source="shipper", read_only=True)
    bid_count = serializers.IntegerField(read_only=True)
    is_multi_stop = serializers.BooleanField(read_only=True)
    # Optional -- a load with no stops behaves exactly as before (plain
    # origin/destination). Given 2+ stops, they become the source of truth
    # and origin/destination/lat/lng below are derived from them (see
    # `_sync_stops`) so every existing reader of those two fields (map
    # markers, list screens, notifications) keeps working unchanged.
    stops = LoadStopSerializer(many=True, required=False)

    class Meta:
        model = Load
        fields = (
            "id", "shipper", "shipper_detail", "title", "cargo_type",
            "weight_kg", "required_truck_type", "origin", "origin_lat",
            "origin_lng", "destination", "dest_lat", "dest_lng",
            "pickup_date", "budget", "description", "image", "status", "bid_count",
            "is_searching", "estimated_distance_km", "estimated_duration_hours",
            "is_multi_stop", "stops", "created_at",
        )
        read_only_fields = ("shipper", "status", "created_at")

    def to_internal_value(self, data):
        # Load photos are required, so creates/edits are almost always sent
        # as multipart (for the image file), not JSON -- and multipart has
        # no native way to carry a list of stop objects. The Flutter client
        # sends `stops` as a JSON-encoded string in that case; accept a
        # plain list too (a JSON body with no file, e.g. some other client).
        stops_raw = data.get("stops") if hasattr(data, "get") else None
        if isinstance(stops_raw, str) and stops_raw.strip():
            try:
                parsed = json.loads(stops_raw)
            except (TypeError, ValueError):
                raise serializers.ValidationError({"stops": "Invalid JSON."})
            # Must become a genuinely plain dict, not a QueryDict (even a
            # copied/mutated one) -- DRF's ListSerializer.get_value() treats
            # anything with .getlist() as HTML form input and parses Django's
            # bracket-array syntax (stops[0][x]=...) instead of just reading
            # the value, silently discarding the JSON list we just set.
            # dict(data) alone isn't enough either -- it reads QueryDict's
            # raw multi-value storage ({"title": ["x"]}), not the flattened
            # view; dict(data.items()) goes through the overridden .items()
            # and gives single values like a normal dict.
            data = dict(data.items())
            data["stops"] = parsed
        return super().to_internal_value(data)

    def validate(self, attrs):
        for field in ("title", "cargo_type", "origin", "destination", "description"):
            value = attrs.get(field)
            if isinstance(value, str):
                attrs[field] = value.strip()
        return attrs

    def validate_stops(self, stops):
        if not stops:
            return stops
        if len(stops) < 2:
            raise serializers.ValidationError(
                "A route needs at least two stops (one pickup, one drop-off)."
            )
        if stops[0]["stop_type"] != LoadStop.StopType.PICKUP:
            raise serializers.ValidationError("The first stop must be a pickup.")
        if stops[-1]["stop_type"] != LoadStop.StopType.DROPOFF:
            raise serializers.ValidationError("The last stop must be a drop-off.")
        return stops

    def create(self, validated_data):
        stops_data = validated_data.pop("stops", None)
        validated_data["shipper"] = self.context["request"].user
        load = super().create(validated_data)
        if stops_data:
            self._sync_stops(load, stops_data)
        return load

    def update(self, instance, validated_data):
        stops_data = validated_data.pop("stops", None)
        load = super().update(instance, validated_data)
        if stops_data is not None:
            self._sync_stops(load, stops_data)
        return load

    def _sync_stops(self, load, stops_data):
        """Replace this load's stops wholesale and derive origin/destination
        (and their lat/lng) from the first pickup and last drop-off, so the
        rest of the app never needs to know stops exist."""
        load.stops.all().delete()
        stops = [
            LoadStop(load=load, sequence=i, **stop_data)
            for i, stop_data in enumerate(stops_data)
        ]
        LoadStop.objects.bulk_create(stops)

        first, last = stops[0], stops[-1]
        load.origin = first.label
        load.origin_lat = first.lat
        load.origin_lng = first.lng
        load.destination = last.label
        load.dest_lat = last.lat
        load.dest_lng = last.lng
        load.save(
            update_fields=["origin", "origin_lat", "origin_lng", "destination", "dest_lat", "dest_lng"]
        )


class LocationPingSerializer(serializers.ModelSerializer):
    class Meta:
        model = LocationPing
        fields = ("id", "lat", "lng", "timestamp")
        read_only_fields = ("timestamp",)


class ProofOfDeliverySerializer(serializers.ModelSerializer):
    class Meta:
        model = ProofOfDelivery
        fields = ("id", "photo", "signature", "received_by", "notes", "created_at")
        read_only_fields = ("created_at",)


class PaymentSerializer(serializers.ModelSerializer):
    class Meta:
        model = Payment
        fields = (
            "id", "amount", "method", "status", "reference", "created_at",
        )
        read_only_fields = ("status", "created_at")


class RatingSerializer(serializers.ModelSerializer):
    class Meta:
        model = Rating
        fields = ("id", "trip", "ratee", "score", "comment", "created_at")
        read_only_fields = ("trip", "ratee", "created_at")

    def validate_score(self, value):
        if not 1 <= value <= 5:
            raise serializers.ValidationError("Choose 1 to 5 stars.")
        return value


class TripSerializer(serializers.ModelSerializer):
    load_detail = LoadSerializer(source="load", read_only=True)
    bid_detail = BidSerializer(source="bid", read_only=True)
    driver_detail = UserSerializer(source="driver", read_only=True)
    pod = ProofOfDeliverySerializer(read_only=True)
    payment = PaymentSerializer(read_only=True)
    # The stars the person asking gave on this trip (null = not rated yet),
    # so the app knows whether to ask for a rating.
    my_rating = serializers.SerializerMethodField()
    # Admins only: the stars both sides gave each other on this trip.
    ratings = serializers.SerializerMethodField()

    class Meta:
        model = Trip
        fields = (
            "id", "load", "load_detail", "bid", "bid_detail", "driver",
            "driver_detail", "status", "current_lat", "current_lng",
            "started_at", "delivered_at", "pod", "payment", "tracking_code",
            "created_at", "my_rating", "ratings",
        )
        read_only_fields = fields

    def get_ratings(self, trip):
        request = self.context.get("request")
        if not request or getattr(request.user, "role", "") != "admin":
            return None
        return [
            {"rater": r.rater_id, "ratee": r.ratee_id, "score": r.score,
             "comment": r.comment, "created_at": r.created_at}
            for r in trip.ratings.all().order_by("created_at")
        ]

    def get_my_rating(self, trip):
        request = self.context.get("request")
        if not request or not request.user.is_authenticated:
            return None
        r = trip.ratings.filter(rater=request.user).first()
        return r.score if r else None


class PublicTripTrackingSerializer(serializers.ModelSerializer):
    """Shared with anyone who has the tracking code -- no login. Deliberately
    excludes anything sensitive: shipper/driver identity beyond a first
    name, contact details, payment/bid amounts, POD photo/signature."""

    load_title = serializers.CharField(source="load.title", read_only=True)
    cargo_type = serializers.CharField(source="load.cargo_type", read_only=True)
    origin = serializers.CharField(source="load.origin", read_only=True)
    destination = serializers.CharField(source="load.destination", read_only=True)
    stops = LoadStopSerializer(source="load.stops", many=True, read_only=True)
    driver_first_name = serializers.SerializerMethodField()
    vehicle = serializers.SerializerMethodField()

    class Meta:
        model = Trip
        fields = (
            "tracking_code", "status", "current_lat", "current_lng",
            "load_title", "cargo_type", "origin", "destination", "stops",
            "driver_first_name", "vehicle", "started_at", "delivered_at",
            "created_at",
        )
        read_only_fields = fields

    def get_driver_first_name(self, trip):
        return trip.driver.first_name or trip.driver.username

    def get_vehicle(self, trip):
        vehicle = getattr(trip.bid, "vehicle", None)
        if not vehicle:
            return None
        return {
            "truck_type": vehicle.get_truck_type_display(),
            "plate_number": vehicle.plate_number,
        }


class SystemConfigurationSerializer(serializers.ModelSerializer):
    class Meta:
        model = SystemConfiguration
        fields = "__all__"
