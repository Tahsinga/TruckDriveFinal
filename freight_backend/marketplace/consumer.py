import logging
import math

from channels.db import database_sync_to_async
from channels.generic.websocket import AsyncJsonWebsocketConsumer
from django.contrib.auth import get_user_model
from django.utils import timezone

from .models import Trip
from .serializers import LocationPingSerializer

logger = logging.getLogger(__name__)


class LocationConsumer(AsyncJsonWebsocketConsumer):
    async def connect(self):
        self.user = self.scope.get("user")
        route_kwargs = self.scope.get("url_route", {}).get("kwargs", {})
        self.trip_id = route_kwargs.get("trip_id")
        self.user_id = self.scope["url_route"]["kwargs"].get("user_id")

        if not self.trip_id or not self.user_id:
            logger.warning(
                "Location socket rejected: missing route params trip_id=%s route_user_id=%s auth_user_id=%s",
                self.trip_id,
                self.user_id,
                getattr(self.user, "pk", None),
            )
            await self.close(code=4002)
            return

        if not self.user or not self.user.is_authenticated:
            self.user = await self.get_user_from_route(self.user_id)

        if not self.user:
            logger.warning(
                "Location socket rejected: unauthenticated trip_id=%s route_user_id=%s",
                self.trip_id,
                self.user_id,
            )
            await self.close(code=4001)
            return

        if str(self.user.pk) != str(self.user_id):
            logger.warning(
                "Location socket rejected: user mismatch trip_id=%s route_user_id=%s auth_user_id=%s",
                self.trip_id,
                self.user_id,
                self.user.pk,
            )
            await self.close(code=4003)
            return

        membership = await self.get_trip_membership(self.trip_id, self.user.pk)
        if not membership["allowed"]:
            logger.warning(
                "Location socket rejected: not trip member trip_id=%s route_user_id=%s auth_user_id=%s",
                self.trip_id,
                self.user_id,
                self.user.pk,
            )
            await self.close(code=4004)
            return

        self.is_driver = membership["is_driver"]
        self.is_shipper = membership["is_shipper"]
        self.shipper_group = f"trip_{self.trip_id}_shippers"

        if self.is_shipper:
            await self.channel_layer.group_add(self.shipper_group, self.channel_name)

        await self.accept()

        role = "driver" if self.is_driver else "shipper"
        logger.info(
            "Location socket connected trip_id=%s user_id=%s role=%s",
            self.trip_id,
            self.user_id,
            role,
        )
        await self.send_json(
            {
                "type": "connected",
                "trip_id": self.trip_id,
                "user_id": self.user_id,
                "role": role,
            }
        )

    async def disconnect(self, close_code):
        if (
            self.channel_layer is not None
            and getattr(self, "is_shipper", False)
            and getattr(self, "shipper_group", None)
        ):
            await self.channel_layer.group_discard(self.shipper_group, self.channel_name)

    async def receive_json(self, content):
        msg_type = content.get("type")
        handlers = {
            "location": self.handle_location,
            "ping": self.handle_ping,
        }

        handler = handlers.get(msg_type)
        if handler:
            await handler(content)
        else:
            await self.send_json({"type": "error", "message": f"unknown type: {msg_type}"})

    async def handle_location(self, content):
        if not getattr(self, "is_driver", False):
            await self.send_json(
                {
                    "type": "error",
                    "message": "only trip driver can publish location",
                }
            )
            return

        lat = content.get("lat")
        lng = content.get("lng")
        speed = content.get("speed")
        heading = content.get("heading")
        ts = timezone.now().isoformat()
        
        if lat is None or lng is None:
            await self.send_json({"type": "error", "message": "lat and lng required"})
            return

        try:
            lat = float(lat)
            lng = float(lng)
        except (TypeError, ValueError):
            await self.send_json({"type": "error", "message": "lat/lng must be numeric"})
            return

        speed_mps = self._to_float(speed)
        heading_deg = self._to_float(heading)

        if not (-90 <= lat <= 90) or not (-180 <= lng <= 180):
            await self.send_json({"type": "error", "message": "invalid coordinates"})
            return

        destination = await self.get_trip_destination(self.trip_id)
        bearing_to_destination = None
        heading_error_deg = None
        forward_velocity_mps = None
        distance_to_destination_m = None
        eta_seconds = None
        if destination is not None:
            dest_lat, dest_lng = destination
            bearing_to_destination = self.calculate_bearing(lat, lng, dest_lat, dest_lng)
            distance_to_destination_m = self.calculate_distance_m(
                lat, lng, dest_lat, dest_lng
            )
            if heading_deg is not None and speed_mps is not None:
                heading_error_deg = self.calculate_heading_error(
                    heading_deg,
                    bearing_to_destination,
                )
                forward_velocity_mps = speed_mps * math.cos(
                    math.radians(heading_error_deg)
                )
                if forward_velocity_mps > 0:
                    eta_seconds = distance_to_destination_m / forward_velocity_mps

        location_data = await self.save_location(self.trip_id, lat, lng)
        await self.channel_layer.group_send(
            self.shipper_group,
            {
                "type": "location_message",
                "trip_id": self.trip_id,
                "user_id": self.user_id,
                "location": location_data,
                "speed": speed_mps,
                "heading": heading_deg,
                "bearing_to_destination": bearing_to_destination,
                "heading_error_deg": heading_error_deg,
                "forward_velocity_mps": forward_velocity_mps,
                "distance_to_destination_m": distance_to_destination_m,
                "eta_seconds": eta_seconds,
                "timestamp": ts,
            },
        )

        await self.send_json(
            {
                "type": "ack",
                "location": location_data,
                "speed": speed_mps,
                "heading": heading_deg,
                "bearing_to_destination": bearing_to_destination,
                "heading_error_deg": heading_error_deg,
                "forward_velocity_mps": forward_velocity_mps,
                "distance_to_destination_m": distance_to_destination_m,
                "eta_seconds": eta_seconds,
                "ts": ts,
            }
        )

    async def handle_ping(self, content):
        await self.send_json({"type": "pong", "ts": timezone.now().isoformat()})

    async def location_message(self, event):
        if not getattr(self, "is_shipper", False):
            return

        await self.send_json({
            "type": "location",
            "trip_id": event.get("trip_id"),
            "user_id": event.get("user_id"),
            "location": event.get("location"),
            "speed": event.get("speed"),
            "heading": event.get("heading"),
            "bearing_to_destination": event.get("bearing_to_destination"),
            "heading_error_deg": event.get("heading_error_deg"),
            "forward_velocity_mps": event.get("forward_velocity_mps"),
            "distance_to_destination_m": event.get("distance_to_destination_m"),
            "eta_seconds": event.get("eta_seconds"),
            "timestamp": event.get("timestamp"),
        })

    @database_sync_to_async
    def get_trip_membership(self, trip_id, user_id):
        try:
            trip = Trip.objects.select_related("load").get(pk=trip_id)
        except Trip.DoesNotExist:
            return {"allowed": False, "is_driver": False, "is_shipper": False}

        is_driver = trip.driver_id == user_id
        is_shipper = trip.load.shipper_id == user_id
        return {
            "allowed": is_driver or is_shipper,
            "is_driver": is_driver,
            "is_shipper": is_shipper,
        }

    @database_sync_to_async
    def save_location(self, trip_id, lat, lng):
        trip = Trip.objects.get(pk=trip_id)
        serializer = LocationPingSerializer(data={"lat": lat, "lng": lng})
        serializer.is_valid(raise_exception=True)
        ping = serializer.save(trip=trip)
        trip.current_lat = ping.lat
        trip.current_lng = ping.lng
        trip.save(update_fields=["current_lat", "current_lng"])
        return LocationPingSerializer(ping).data

    @database_sync_to_async
    def get_user_from_route(self, user_id):
        user_model = get_user_model()
        try:
            return user_model.objects.get(pk=user_id)
        except user_model.DoesNotExist:
            return None

    @database_sync_to_async
    def get_trip_destination(self, trip_id):
        try:
            trip = Trip.objects.select_related("load").get(pk=trip_id)
        except Trip.DoesNotExist:
            return None

        if trip.load.dest_lat is None or trip.load.dest_lng is None:
            return None

        return float(trip.load.dest_lat), float(trip.load.dest_lng)

    def calculate_bearing(self, lat1, lng1, lat2, lng2):
        """Initial bearing from point 1 to point 2 in degrees (0..360)."""
        phi1 = math.radians(lat1)
        phi2 = math.radians(lat2)
        delta_lambda = math.radians(lng2 - lng1)

        y = math.sin(delta_lambda) * math.cos(phi2)
        x = math.cos(phi1) * math.sin(phi2) - (
            math.sin(phi1) * math.cos(phi2) * math.cos(delta_lambda)
        )

        bearing = math.degrees(math.atan2(y, x))
        return (bearing + 360) % 360

    def calculate_heading_error(self, heading_deg, bearing_deg):
        """Smallest absolute angular difference in degrees (0..180)."""
        return abs(((bearing_deg - heading_deg + 540) % 360) - 180)

    def calculate_distance_m(self, lat1, lng1, lat2, lng2):
        """Great-circle distance in meters (Haversine)."""
        radius_m = 6371000.0
        phi1 = math.radians(lat1)
        phi2 = math.radians(lat2)
        delta_phi = math.radians(lat2 - lat1)
        delta_lambda = math.radians(lng2 - lng1)

        a = (
            math.sin(delta_phi / 2) ** 2
            + math.cos(phi1) * math.cos(phi2) * math.sin(delta_lambda / 2) ** 2
        )
        c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))
        return radius_m * c

    def _to_float(self, value):
        if value is None:
            return None
        try:
            return float(value)
        except (TypeError, ValueError):
            return None