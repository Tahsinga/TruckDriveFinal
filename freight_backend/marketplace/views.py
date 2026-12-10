#uvicorn config.asgi:application --host 0.0.0.0 --port 8000
from datetime import timedelta

from django.conf import settings
from django.contrib.auth import get_user_model
from django.db import IntegrityError, transaction
from django.db.models import Q
from django.utils import timezone
from math import asin, cos, radians, sin, sqrt
from rest_framework import permissions, status, viewsets
from rest_framework.exceptions import ValidationError
from rest_framework.decorators import action
from rest_framework.throttling import ScopedRateThrottle
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework.permissions import AllowAny, IsAuthenticated
from django.shortcuts import render
from django.http import Http404
from messaging.models import ChatRoom
from .models import (
    Bid, Load, LoadStop, LocationPing, Payment, ProofOfDelivery, Rating, Trip,
    Vehicle, SystemConfiguration,
)
from .permissions import IsDriver, IsShipper, IsAdmin



from notifications.utils import send_user_notification, broadcast_driver_notification
from notifications.models import Notification
from verification.gate import require_verified
from .serializers import (
    BidSerializer, LoadSerializer, LocationPingSerializer, PaymentSerializer,
    ProofOfDeliverySerializer, PublicTripTrackingSerializer, RatingSerializer,
    TripSerializer, VehicleSerializer, SystemConfigurationSerializer,
)

User = get_user_model()


_DRIVER_PRESENCE = {}


def _distance_km(lat1, lng1, lat2, lng2):
    """Great-circle distance (Haversine) in kilometers."""
    r = 6371.0
    dlat = radians(lat2 - lat1)
    dlng = radians(lng2 - lng1)
    a = (
        sin(dlat / 2) ** 2
        + cos(radians(lat1)) * cos(radians(lat2)) * sin(dlng / 2) ** 2
    )
    return 2 * r * asin(sqrt(a))


class PresenceUpdateView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        lat = request.data.get("lat")
        lng = request.data.get("lng")
        is_online = bool(request.data.get("is_online", True))
        # Which way the phone (truck) faces, degrees from north, if known.
        try:
            heading = float(request.data.get("heading")) % 360
        except (TypeError, ValueError):
            heading = None

        try:
            lat = float(lat)
            lng = float(lng)
        except (TypeError, ValueError):
            return Response(
                {"detail": "lat and lng must be numeric."},
                status=status.HTTP_400_BAD_REQUEST,
            )   

        # Only drivers appear on shippers' maps. A shipper's phone sends its
        # location too (the map does on open); storing it here made the
        # shipper show up as an extra "driver" -- even to themselves.
        if not request.user.is_driver:
            _DRIVER_PRESENCE.pop(request.user.id, None)
            return Response({"ok": True, "stored": False}, status=status.HTTP_200_OK)

        _DRIVER_PRESENCE[request.user.id] = {
            "id": request.user.id,
            "lat": lat,
            "lng": lng,
            "is_online": is_online,
            "heading": heading,
            "username": request.user.username,
            "rating_avg": float(getattr(request.user, "rating_avg", 0) or 0),
            "rating_count": int(getattr(request.user, "rating_count", 0) or 0),
            "updated_at": timezone.now(),
        }

        return Response({"ok": True}, status=status.HTTP_200_OK)


# A driver whose app hasn't sent a location for this long is treated as
# gone (app closed or killed without going offline), so their truck leaves
# shippers' maps quickly. Online apps send every ~20 s.
PRESENCE_TTL = timedelta(seconds=45)


def live_driver_presence(row):
    """The presence row is a current, online driver."""
    if not row or not row.get("is_online"):
        return False
    updated = row.get("updated_at")
    return updated is not None and timezone.now() - updated <= PRESENCE_TTL


# Trip states in which a driver is busy with a load and can't take another.
ACTIVE_TRIP_STATUSES = (
    Trip.Status.ASSIGNED,
    Trip.Status.PICKED_UP,
    Trip.Status.IN_TRANSIT,
)


def driver_has_active_trip(driver):
    return Trip.objects.filter(driver=driver, status__in=ACTIVE_TRIP_STATUSES).exists()


class PresenceNearbyView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        try:
            lat = float(request.query_params.get("lat"))
            lng = float(request.query_params.get("lng"))
            radius_km = float(request.query_params.get("radius_km", 50))
        except (TypeError, ValueError):
            return Response(
                {"detail": "lat/lng/radius_km must be numeric."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        if request.user.is_shipper:
            # Drivers already on a trip aren't available, so don't list them.
            busy = set(
                Trip.objects.filter(status__in=ACTIVE_TRIP_STATUSES)
                .values_list("driver_id", flat=True)
            )
            rows = list(_DRIVER_PRESENCE.values())
            # Only drivers an admin has checked are shown to shippers.
            cleared = set(
                User.objects.filter(id__in=[r["id"] for r in rows])
                .filter(Q(is_verified=True) | Q(role="admin"))
                .values_list("id", flat=True)
            ) if settings.REQUIRE_VERIFICATION else None
            results = []
            for row in rows:
                if row["id"] == request.user.id or row["id"] in busy:
                    continue
                if cleared is not None and row["id"] not in cleared:
                    continue
                if not live_driver_presence(row):
                    continue
                dist = _distance_km(lat, lng, row["lat"], row["lng"])
                if dist <= radius_km:
                    results.append({
                        "id": row["id"],
                        "lat": row["lat"],
                        "lng": row["lng"],
                        "truck_type": "Truck",
                        "capacity_tonnes": "?",
                        "username": row["username"],
                        "rating_avg": row["rating_avg"],
                        "rating_count": row.get("rating_count", 0),
                        "distance_km": round(dist, 2),
                        "is_online": row["is_online"],
                        "heading": row.get("heading"),
                    })

            return Response({"type": "drivers", "results": results})

        loads = Load.objects.filter(
            status=Load.Status.OPEN,
            is_searching=True,
            origin_lat__isnull=False,
            origin_lng__isnull=False,
        ).select_related("shipper").prefetch_related("stops")

        results = []
        for load in loads:
            dist = _distance_km(lat, lng, load.origin_lat, load.origin_lng)
            if dist <= radius_km:
                # Full load payload (same as /loads/) so the driver's map card
                # and details page can show everything, plus map fields.
                data = LoadSerializer(load, context={"request": request}).data
                data.update({
                    "lat": load.origin_lat,
                    "lng": load.origin_lng,
                    "distance_km": round(dist, 2),
                })
                results.append(data)

        return Response({"type": "loads", "results": results})


def _get_trip_by_tracking_code(tracking_code):
    try:
        return Trip.objects.select_related(
            "load", "driver", "bid", "bid__vehicle"
        ).prefetch_related("load__stops").get(
            tracking_code=(tracking_code or "").strip().upper()
        )
    except Trip.DoesNotExist:
        return None


class PublicTrackView(APIView):
    """No login required -- anyone with the code (e.g. a shipper's own
    customer) can look up a trip's status. See PublicTripTrackingSerializer
    for exactly what is/isn't exposed."""

    permission_classes = [AllowAny]
    throttle_classes = [ScopedRateThrottle]
    throttle_scope = "track"

    def get(self, request, tracking_code):
        trip = _get_trip_by_tracking_code(tracking_code)
        if trip is None:
            return Response({"detail": "No shipment found for that code."},
                            status=status.HTTP_404_NOT_FOUND)
        return Response(PublicTripTrackingSerializer(trip).data)


def public_track_page(request, tracking_code=""):
    """Human-facing counterpart to PublicTrackView -- a plain web page so
    the link works for someone without the app installed, same pattern as
    accounts/reset_password_form.html."""
    # The path segment covers a direct shared link (/track/AB12CD34/); the
    # query param covers the on-page search box submitting to /track/?code=.
    tracking_code = tracking_code or request.GET.get("code", "")
    trip = _get_trip_by_tracking_code(tracking_code) if tracking_code else None
    return render(request, "track.html", {
        "tracking_code": tracking_code.strip().upper(),
        "trip": trip,
        "data": PublicTripTrackingSerializer(trip).data if trip else None,
    })


class VehicleViewSet(viewsets.ModelViewSet):
    serializer_class = VehicleSerializer
    permission_classes = [IsDriver]

    def get_queryset(self):
        user = self.request.user
        if not (user.is_authenticated and getattr(user, "role", "") == "admin"):
            return Vehicle.objects.filter(owner=user)

        # Admin dashboard: every truck, with search + filters.
        qs = Vehicle.objects.select_related("owner").order_by("-created_at")
        p = self.request.query_params
        if p.get("search"):
            term = p["search"].strip()
            qs = qs.filter(
                Q(plate_number__icontains=term) | Q(make_model__icontains=term)
                | Q(owner__username__icontains=term) | Q(owner__first_name__icontains=term)
                | Q(owner__last_name__icontains=term) | Q(owner__company_name__icontains=term)
                | Q(owner__phone__icontains=term)
            )
        if p.get("truck_type"):
            qs = qs.filter(truck_type=p["truck_type"])
        if p.get("is_active") in ("true", "false"):
            qs = qs.filter(is_active=p["is_active"] == "true")
        if p.get("owner"):
            qs = qs.filter(owner_id=p["owner"])
        return qs


class LoadViewSet(viewsets.ModelViewSet):
    """Shippers create/manage loads. Drivers browse open loads.

    GET /api/loads/                 -> role-aware list
    GET /api/loads/?status=open     -> filter
    GET /api/loads/mine/            -> shipper's own loads
    GET /api/loads/{id}/bids/       -> bids on a load (shipper only)
    """

    serializer_class = LoadSerializer
    filterset_fields = ["status", "required_truck_type", "origin", "destination"]
    search_fields = ["title", "cargo_type", "origin", "destination"]
    ordering_fields = ["created_at", "pickup_date", "weight_kg"]

    def get_permissions(self):
        if self.action in ("create", "update", "partial_update", "destroy"):
            return [IsShipper()]
        return [permissions.IsAuthenticated()]

    def get_queryset(self):
        user = self.request.user
        if user.is_authenticated and getattr(user, "role", "") == "admin":
            return Load.objects.all()
        if user.is_shipper:
            return Load.objects.filter(shipper=user)

        # Drivers only see active, broadcasted requests that are still open.
        return Load.objects.filter(
            status=Load.Status.OPEN,
            is_searching=True,
        ).exclude(status=Load.Status.CANCELLED)

    def create(self, request, *args, **kwargs):
        require_verified(request.user, "post a load")
        return super().create(request, *args, **kwargs)

    def perform_create(self, serializer):
        load = serializer.save(shipper=self.request.user)
        # Notify all drivers about the new load
        broadcast_driver_notification(
            title="New Load Available",
            message=f"New load posted: {load.title} from {load.origin} to {load.destination}.",
            notification_type=Notification.NotificationType.LOAD_POSTED,
            data={
                "load_id": load.id,
                "title": load.title,
                "image": self.request.build_absolute_uri(load.image.url) if load.image else None,
                "origin": load.origin,
                "destination": load.destination,
                "weight": str(load.weight_kg)
            }
        )

    @action(detail=True, methods=["post"], permission_classes=[IsShipper])
    def broadcast(self, request, pk=None):
        """Shipper toggles broadcasting visibility for a load.

        Accepts JSON body: {"is_searching": true|false}
        """
        load = self.get_object()
        if load.shipper != request.user:
            return Response({"detail": "Not your load."}, status=status.HTTP_403_FORBIDDEN)
        val = request.data.get("is_searching")
        if val is None:
            # Toggle if not explicitly provided
            load.is_searching = not load.is_searching
        else:
            load.is_searching = bool(val)
        load.save(update_fields=["is_searching"])

        if load.is_searching:
            broadcast_driver_notification(
                title="New Request Nearby",
                message=f"A shipper is looking for a truck for '{load.title}'.",
                notification_type=Notification.NotificationType.LOAD_POSTED,
                data={
                    "load_id": load.id,
                    "title": load.title,
                    "origin": load.origin,
                    "destination": load.destination
                }
            )

        return Response({"id": load.id, "is_searching": load.is_searching})


    @action(detail=True, methods=["patch"], url_name="cancel")
    def cancel(self, request, pk=None):
        load = self.get_object()
        if load.shipper != request.user and getattr(request.user, "role", "") != "admin":
            return Response({"detail": "Not your load."}, status=status.HTTP_403_FORBIDDEN)

        load.status = Load.Status.CANCELLED
        load.is_searching = False
        load.save(update_fields=["status", "is_searching"])
        return Response({"detail": "Load Cancelled"}, status=status.HTTP_200_OK)

    @action(detail=False, methods=["get"])
    def mine(self, request):
        qs = Load.objects.filter(shipper=request.user)
        page = self.paginate_queryset(qs)
        serializer = self.get_serializer(page or qs, many=True)
        return (self.get_paginated_response(serializer.data)
                if page is not None else Response(serializer.data))

    @action(detail=True, methods=["get"])
    def bids(self, request, pk=None):
        load = self.get_object()
        if load.shipper != request.user and getattr(request.user, "role", "") != "admin":
            return Response(
                {"detail": "Not your load."}, status=status.HTTP_403_FORBIDDEN
            )
        serializer = BidSerializer(
            load.bids.filter(status=Bid.Status.PENDING), many=True, context={"request": request}
        )
        return Response(serializer.data)

    @action(detail=True, methods=["post"], permission_classes=[permissions.IsAuthenticated])
    def message_shipper(self, request, pk=None):
        """Driver initiates or retrieves conversation with shipper about a load."""
        load = self.get_object()
        participant_ids = [load.shipper.id, request.user.id]
        room_name = f"load-{load.id}-{min(participant_ids)}"

        existing_rooms = ChatRoom.objects.filter(type="DM", member__in=participant_ids).distinct()
        for room in existing_rooms:
            if set(room.member.values_list("id", flat=True)) == set(participant_ids):
                return Response({"room_id": room.roomId, "name": room.name}, status=status.HTTP_200_OK)

        room = ChatRoom.objects.create(type="DM", name=room_name)
        room.member.set(participant_ids)

        return Response({"room_id": room.roomId, "name": room.name}, status=status.HTTP_201_CREATED)

    @action(detail=True, methods=["post"], permission_classes=[IsShipper])
    def message_driver(self, request, pk=None):
        """Shipper initiates conversation with a specific driver about a load.
        
        Requires: driver_id in request body
        """
        load = self.get_object()
        if load.shipper != request.user:
            return Response(
                {"detail": "Not your load."}, status=status.HTTP_403_FORBIDDEN
            )
        
        driver_id = request.data.get("driver_id")
        if not driver_id:
            return Response(
                {"error": "driver_id is required"}, 
                status=status.HTTP_400_BAD_REQUEST
            )
        
        participant_ids = [load.shipper.id, driver_id]
        room_name = f"load-{load.id}-{min(participant_ids)}"

        existing_rooms = ChatRoom.objects.filter(type="DM", member__in=participant_ids).distinct()
        for room in existing_rooms:
            if set(room.member.values_list("id", flat=True)) == set(participant_ids):
                return Response({"room_id": room.roomId, "name": room.name}, status=status.HTTP_200_OK)

        room = ChatRoom.objects.create(type="DM", name=room_name)
        room.member.set(participant_ids)

        return Response({"room_id": room.roomId, "name": room.name}, status=status.HTTP_201_CREATED)


class BidViewSet(viewsets.ModelViewSet):
    """Drivers place bids; shippers accept one.

    POST /api/bids/                 -> driver creates a bid
    POST /api/bids/{id}/accept/     -> shipper accepts; spins up a Trip
    GET  /api/bids/mine/            -> driver's own bids
    """

    serializer_class = BidSerializer

    def get_permissions(self):
        if self.action == "create":
            return [IsDriver()]
        if self.action == "accept":
            return [IsShipper()]
        return [permissions.IsAuthenticated()]

    def get_queryset(self):
        user = self.request.user
        if user.is_authenticated and getattr(user, "role", "") == "admin":
            return Bid.objects.all()
        if user.is_shipper:
            return Bid.objects.filter(load__shipper=user)
        return Bid.objects.filter(driver=user)

    def create(self, request, *args, **kwargs):
        require_verified(request.user, "send offers")
        return super().create(request, *args, **kwargs)

    def perform_create(self, serializer):
        # One load at a time: a driver on an active trip can't bid.
        if driver_has_active_trip(self.request.user):
            raise ValidationError(
                {"detail": "You're already on a trip. Finish it before bidding on another load."}
            )
        try:
            serializer.save(driver=self.request.user)
        except IntegrityError:
            # A bid from this driver on this load already exists — update it instead
            load = serializer.validated_data["load"]
            price = serializer.validated_data["price"]
            eta = serializer.validated_data.get("eta_hours")
            
            instance = Bid.objects.get(load=load, driver=self.request.user)
            instance.price = price
            if eta is not None:
                instance.eta_hours = eta
            instance.status = Bid.Status.PENDING
            instance.created_at = timezone.now()
            instance.save()
            # Populate the serializer with the updated instance
            serializer.instance = instance


    @action(detail=False, methods=["get"])
    def mine(self, request):
        qs = Bid.objects.filter(driver=request.user)
        serializer = self.get_serializer(qs, many=True)
        return Response(serializer.data)

    @action(detail=True, methods=["post"], permission_classes=[permissions.IsAuthenticated])
    def message_other(self, request, pk=None):
        """Start or retrieve conversation about this bid.
        
        Drivers message shippers and vice versa.
        """
        bid = self.get_object()
        
        # Determine the other party
        if request.user == bid.driver:
            other_user = bid.load.shipper
        elif request.user == bid.load.shipper:
            other_user = bid.driver
        else:
            return Response(
                {"detail": "You are not part of this bid."},
                status=status.HTTP_403_FORBIDDEN
            )
        
        participant_ids = [request.user.id, other_user.id]
        room_name = f"bid-{bid.id}-{min(participant_ids)}"

        existing_rooms = ChatRoom.objects.filter(type="DM", member__in=participant_ids).distinct()
        for room in existing_rooms:
            if set(room.member.values_list("id", flat=True)) == set(participant_ids):
                return Response({"room_id": room.roomId, "name": room.name}, status=status.HTTP_200_OK)

        room = ChatRoom.objects.create(type="DM", name=room_name)
        room.member.set(participant_ids)

        return Response({"room_id": room.roomId, "name": room.name}, status=status.HTTP_201_CREATED)

    
    @action(detail=True, methods=["post"], permission_classes=[IsShipper])
    @transaction.atomic
    def accept(self, request, pk=None):
        bid = self.get_object()
        load = bid.load
        if load.shipper != request.user and getattr(request.user, "role", "") != "admin":
            return Response(
                {"detail": "Not your load."}, status=status.HTTP_403_FORBIDDEN
            )
        if load.status != Load.Status.OPEN:
            return Response(
                {"detail": "Load is no longer open."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        # The driver may have been assigned another load since bidding.
        if driver_has_active_trip(bid.driver):
            return Response(
                {"detail": "This driver is already on another trip. Choose another offer."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        # Accept this bid, reject the rest, assign the load, create the trip.
        bid.status = Bid.Status.ACCEPTED
        bid.save(update_fields=["status"])
        load.bids.exclude(pk=bid.pk).update(status=Bid.Status.REJECTED)
        load.status = Load.Status.ASSIGNED
        load.save(update_fields=["status"])

        trip = Trip.objects.create(load=load, bid=bid, driver=bid.driver)
        Payment.objects.create(
            trip=trip, amount=bid.price,
            method=Payment.Method.ECOCASH, status=Payment.Status.ESCROW,
        )

        room_name = f"{load.title} - {load.pickup_date.isoformat()}"
        room, _ = ChatRoom.objects.update_or_create(
            name=room_name,
            defaults={"type": "DM"},
        )
        room.member.set([load.shipper, bid.driver])

        # Notify driver about accepted bid
        send_user_notification(
            user=bid.driver,
            title="You got the job!",
            message=f"Your offer on '{load.title}' was accepted. Open innTruck to confirm you're coming.",
            notification_type=Notification.NotificationType.BID_ACCEPTED,
            data={
                "trip_id": trip.id,
                "load_id": load.id,
                "load_title": load.title
            }
        )

        return Response(
            TripSerializer(trip, context={"request": request}).data,
            status=status.HTTP_201_CREATED,
        )
    @action(detail=True, methods=["post"], permission_classes=[IsShipper])
    @transaction.atomic
    def reject(self, request, pk=None):
        bid = self.get_object()
        load = bid.load
        if load.shipper != request.user and getattr(request.user, "role", "") != "admin":
            return Response(
                {"detail": "Not your load."}, status=status.HTTP_403_FORBIDDEN
            )
        if load.status != Load.Status.OPEN:
            return Response(
                {"detail": "Load is no longer open."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        # Reject this bid
        bid.status = Bid.Status.REJECTED
        bid.save(update_fields=["status"])

        send_user_notification(
            user=bid.driver,
            title="Bid Rejected",
            message=f"Your bid for load '{load.title}' was rejected.",
            notification_type=Notification.NotificationType.SYSTEM,
            data={"load_id": load.id, "bid_id": bid.id}
        )

        return Response(
            {"detail": "Bid rejected."}, status=status.HTTP_200_OK
        )



class TripViewSet(viewsets.ReadOnlyModelViewSet):
    """Trip lifecycle: status updates, GPS pings, POD, completion, rating."""

    serializer_class = TripSerializer

    def get_queryset(self):
        user = self.request.user
        if user.is_authenticated and getattr(user, "role", "") == "admin":
            return Trip.objects.all()
        return Trip.objects.filter(
            Q(driver=user) | Q(load__shipper=user)
        ).distinct()

    @action(detail=True, methods=["post"], permission_classes=[IsDriver])
    def confirm(self, request, pk=None):
        """The driver answers "Yes, I'm coming" after their offer was accepted."""
        trip = self.get_object()
        if trip.driver != request.user:
            return Response({"detail": "Not your trip."},
                            status=status.HTTP_403_FORBIDDEN)
        if trip.status != Trip.Status.ASSIGNED:
            return Response({"detail": "This trip is no longer waiting for you."},
                            status=status.HTTP_400_BAD_REQUEST)
        name = request.user.get_full_name() or request.user.username
        send_user_notification(
            user=trip.load.shipper,
            title="Driver confirmed",
            message=f"{name} confirmed and is coming to collect '{trip.load.title}'.",
            notification_type=Notification.NotificationType.SYSTEM,
            data={"trip_id": trip.id, "load_id": trip.load.id,
                  "status": trip.status, "load_title": trip.load.title},
        )
        return Response(self.get_serializer(trip).data)

    @action(detail=True, methods=["post"], permission_classes=[IsDriver])
    @transaction.atomic
    def decline(self, request, pk=None):
        """The driver answers "No, I can't come" after their offer was accepted.

        The trip is called off and the load goes back to the shipper, open
        again with the other offers back on the table, so they can pick
        someone else.
        """
        trip = self.get_object()
        if trip.driver != request.user:
            return Response({"detail": "Not your trip."},
                            status=status.HTTP_403_FORBIDDEN)
        if trip.status != Trip.Status.ASSIGNED:
            return Response({"detail": "This trip can no longer be declined."},
                            status=status.HTTP_400_BAD_REQUEST)

        load = trip.load
        bid_id = trip.bid_id
        trip.status = Trip.Status.CANCELLED
        answer = self.get_serializer(trip).data
        # The trip never started: remove it (and its escrow record) so the
        # shipper can accept another offer (a load has at most one trip).
        trip.delete()
        Bid.objects.filter(pk=bid_id).update(status=Bid.Status.WITHDRAWN)
        # Offers turned down when this one was accepted come back.
        load.bids.exclude(pk=bid_id).filter(
            status=Bid.Status.REJECTED
        ).update(status=Bid.Status.PENDING)
        load.status = Load.Status.OPEN
        load.is_searching = True
        load.save(update_fields=["status", "is_searching"])

        name = request.user.get_full_name() or request.user.username
        send_user_notification(
            user=load.shipper,
            title="Driver can't come",
            message=(f"{name} can no longer take '{load.title}'. "
                     "Your load is open again: choose another offer."),
            notification_type=Notification.NotificationType.SYSTEM,
            data={"load_id": load.id, "load_title": load.title},
        )
        return Response(answer)

    @action(detail=True, methods=["post"], permission_classes=[IsDriver])
    def update_status(self, request, pk=None):
        trip = self.get_object()
        if trip.driver != request.user:
            return Response({"detail": "Not your trip."},
                            status=status.HTTP_403_FORBIDDEN)
        new_status = request.data.get("status")
        valid = dict(Trip.Status.choices)
        if new_status not in valid:
            return Response({"detail": "Invalid status."},
                            status=status.HTTP_400_BAD_REQUEST)
        trip.status = new_status
        if new_status == Trip.Status.PICKED_UP and not trip.started_at:
            trip.started_at = timezone.now()
            trip.load.status = Load.Status.IN_TRANSIT
            trip.load.save(update_fields=["status"])
        if new_status == Trip.Status.DELIVERED:
            trip.delivered_at = timezone.now()
            trip.load.status = Load.Status.DELIVERED
            trip.load.save(update_fields=["status"])
        trip.save()

        # Notify shipper about trip status change
        status_label = new_status.replace('_', ' ').title()
        send_user_notification(
            user=trip.load.shipper,
            title=f"Trip Update: {status_label}",
            message=f"The status of your trip for '{trip.load.title}' has been updated to {status_label}.",
            notification_type=Notification.NotificationType.TRIP_STARTED if new_status == Trip.Status.PICKED_UP else Notification.NotificationType.SYSTEM,
            data={
                "trip_id": trip.id,
                "status": new_status,
                "load_title": trip.load.title
            }
        )

        return Response(self.get_serializer(trip).data)

    @action(detail=True, methods=["post"], permission_classes=[IsDriver])
    def complete_stop(self, request, pk=None):
        """Driver marks one waypoint on a multi-stop load's route as done.
        Independent of the overall trip status -- the driver still finishes
        the trip via update_status/pod/complete as before; this just tracks
        progress along the way for the shipper watching the trip."""
        trip = self.get_object()
        if trip.driver != request.user:
            return Response({"detail": "Not your trip."},
                            status=status.HTTP_403_FORBIDDEN)

        stop_id = request.data.get("stop_id")
        try:
            stop = trip.load.stops.get(pk=stop_id)
        except (LoadStop.DoesNotExist, ValueError, TypeError):
            return Response({"detail": "Stop not found on this load."},
                            status=status.HTTP_404_NOT_FOUND)

        if stop.status != LoadStop.Status.COMPLETED:
            stop.status = LoadStop.Status.COMPLETED
            stop.completed_at = timezone.now()
            stop.save(update_fields=["status", "completed_at"])

            send_user_notification(
                user=trip.load.shipper,
                title="Stop completed",
                message=f"{stop.get_stop_type_display()} at {stop.label} is done "
                        f"for '{trip.load.title}'.",
                notification_type=Notification.NotificationType.SYSTEM,
                data={
                    "trip_id": trip.id,
                    "stop_id": stop.id,
                    "load_title": trip.load.title,
                },
            )

        return Response(self.get_serializer(trip).data)

    @action(detail=True, methods=["get"])
    def track(self, request, pk=None):
        """Latest position + breadcrumb for the map (admin dashboard, shipper).

        Drivers now push pings over the trip WebSocket (consumer.py), which
        still writes LocationPing rows and trip.current_lat/lng -- this is the
        read side. get_object() limits it to the trip's driver, its shipper
        and admins."""
        trip = self.get_object()
        # Newest 200 pings, returned oldest-first so the line draws in order.
        pings = list(trip.pings.order_by("-timestamp")[:200])[::-1]
        current = None
        if trip.current_lat is not None and trip.current_lng is not None:
            current = {"lat": trip.current_lat, "lng": trip.current_lng}
        return Response({
            "current": current,
            "status": trip.status,
            "history": LocationPingSerializer(pings, many=True).data,
        })

    @action(detail=True, methods=["post"], permission_classes=[IsDriver])
    def pod(self, request, pk=None):
        """Driver uploads proof of delivery (photo + receiver name)."""
        trip = self.get_object()
        if trip.driver != request.user:
            return Response({"detail": "Not your trip."},
                            status=status.HTTP_403_FORBIDDEN)
        serializer = ProofOfDeliverySerializer(
            getattr(trip, "pod", None), data=request.data, partial=True
        )
        serializer.is_valid(raise_exception=True)
        serializer.save(trip=trip)
        return Response(serializer.data, status=status.HTTP_201_CREATED)

    @action(detail=True, methods=["post"], permission_classes=[permissions.IsAuthenticated])
    def cancel(self, request, pk=None):
        """Either party cancels the trip before pickup."""
        trip = self.get_object()
        user = request.user
        if user != trip.driver and user != trip.load.shipper:
            return Response({"detail": "Not part of this trip."},
                            status=status.HTTP_403_FORBIDDEN)
        if trip.status != Trip.Status.ASSIGNED:
            return Response(
                {"detail": "Trip can only be cancelled before pickup."},
                status=status.HTTP_400_BAD_REQUEST
            )

        trip.status = Trip.Status.CANCELLED
        trip.save(update_fields=["status"])
        trip.load.status = Load.Status.CANCELLED
        trip.load.is_searching = False
        trip.load.save(update_fields=["status", "is_searching"])
        if hasattr(trip, "payment"):
            trip.payment.status = Payment.Status.REFUNDED
            trip.payment.save(update_fields=["status"])

        other_party = trip.load.shipper if user == trip.driver else trip.driver
        send_user_notification(
            user=other_party,
            title="Trip Cancelled",
            message=f"The trip for '{trip.load.title}' has been cancelled.",
            notification_type=Notification.NotificationType.SYSTEM,
            data={
                "trip_id": trip.id,
                "status": trip.status,
                "load_title": trip.load.title
            }
        )

        return Response(self.get_serializer(trip).data)

    @action(detail=True, methods=["post"], permission_classes=[IsShipper])
    def complete(self, request, pk=None):
        """Shipper confirms delivery -> release escrow, close the trip."""
        trip = self.get_object()
        if trip.load.shipper != request.user:
            return Response({"detail": "Not your trip."},
                            status=status.HTTP_403_FORBIDDEN)
        trip.status = Trip.Status.COMPLETED
        trip.save(update_fields=["status"])
        if hasattr(trip, "payment"):
            trip.payment.status = Payment.Status.RELEASED
            trip.payment.save(update_fields=["status"])

        # Notify driver about trip completion
        send_user_notification(
            user=trip.driver,
            title="Trip Completed",
            message=f"The shipper has confirmed delivery for '{trip.load.title}'. Payment has been released.",
            notification_type=Notification.NotificationType.TRIP_COMPLETED,
            data={
                "trip_id": trip.id,
                "status": trip.status,
                "load_title": trip.load.title
            }
        )

        return Response(self.get_serializer(trip).data)

    @action(detail=True, methods=["post"], permission_classes=[permissions.IsAuthenticated])
    def rate(self, request, pk=None):
        """Either party rates the other after completion."""
        trip = self.get_object()
        user = request.user
        if user == trip.driver:
            ratee = trip.load.shipper
        elif user == trip.load.shipper:
            ratee = trip.driver
        else:
            return Response({"detail": "Not part of this trip."},
                            status=status.HTTP_403_FORBIDDEN)

        # Only once the load has been delivered.
        if trip.status not in (Trip.Status.DELIVERED, Trip.Status.COMPLETED):
            return Response({"detail": "You can rate once the load is delivered."},
                            status=status.HTTP_400_BAD_REQUEST)

        if Rating.objects.filter(trip=trip, rater=user).exists():
            return Response({"detail": "You have already rated this trip."},
                            status=status.HTTP_400_BAD_REQUEST)

        serializer = RatingSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        rating = serializer.save(trip=trip, rater=user, ratee=ratee)

        # Recompute the ratee's rolling average.
        agg = ratee.ratings_received.all()
        total = sum(r.score for r in agg)
        ratee.rating_count = agg.count()
        ratee.rating_avg = round(total / ratee.rating_count, 2)
        ratee.save(update_fields=["rating_avg", "rating_count"])

        # Their cached map presence shows the new average straight away.
        row = _DRIVER_PRESENCE.get(ratee.id)
        if row is not None:
            row["rating_avg"] = float(ratee.rating_avg)
            row["rating_count"] = ratee.rating_count

        # Tell them (their app refreshes their rating on this message).
        stars = "★" * rating.score + "☆" * (5 - rating.score)
        try:
            send_user_notification(
                user=ratee,
                title=f"You got {rating.score} star{'s' if rating.score != 1 else ''}",
                message=f"{stars} for '{trip.load.title}'"
                + (f': "{rating.comment}"' if rating.comment else ""),
                notification_type=Notification.NotificationType.SYSTEM,
                data={"trip_id": trip.id, "rating": rating.score, "type": "rating"},
            )
        except Exception:
            pass  # a failed notification must not undo the rating
        return Response(RatingSerializer(rating).data,
                        status=status.HTTP_201_CREATED)

    @action(detail=True, methods=["post"], permission_classes=[permissions.IsAuthenticated])
    def message(self, request, pk=None):
        """Start or retrieve conversation about this trip.
        
        Both driver and shipper can use this to message each other.
        """
        trip = self.get_object()
        
        # Determine the other party
        if request.user == trip.driver:
            other_user = trip.load.shipper
        elif request.user == trip.load.shipper:
            other_user = trip.driver
        else:
            return Response(
                {"detail": "You are not part of this trip."},
                status=status.HTTP_403_FORBIDDEN
            )
        
        participant_ids = [request.user.id, other_user.id]
        room_name = f"trip-{trip.id}-{min(participant_ids)}"

        existing_rooms = ChatRoom.objects.filter(type="DM", member__in=participant_ids).distinct()
        for room in existing_rooms:
            if set(room.member.values_list("id", flat=True)) == set(participant_ids):
                return Response({"room_id": room.roomId, "name": room.name}, status=status.HTTP_200_OK)

        room = ChatRoom.objects.create(type="DM", name=room_name)
        room.member.set(participant_ids)

        return Response({"room_id": room.roomId, "name": room.name}, status=status.HTTP_201_CREATED)


class SystemConfigurationView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        config = SystemConfiguration.get_settings()
        serializer = SystemConfigurationSerializer(config)
        return Response(serializer.data)

    def patch(self, request):
        """Admins edit the app-wide settings from the dashboard."""
        if getattr(request.user, "role", "") != "admin":
            return Response({"detail": "Only admins can change settings."},
                            status=status.HTTP_403_FORBIDDEN)
        config = SystemConfiguration.get_settings()
        serializer = SystemConfigurationSerializer(config, data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        serializer.save()
        return Response(serializer.data)


class MyRatingsView(APIView):
    """GET /api/ratings/mine/ -- ratings I've received: my average, how many
    of each star, and the latest reviews (who, which load, what they said)."""

    permission_classes = [IsAuthenticated]

    def get(self, request):
        qs = (
            Rating.objects.filter(ratee=request.user)
            .select_related("rater", "trip__load")
            .order_by("-created_at")
        )
        counts = {str(i): 0 for i in range(1, 6)}
        for score in qs.values_list("score", flat=True):
            counts[str(score)] = counts.get(str(score), 0) + 1
        reviews = []
        for r in qs[:50]:
            name = f"{r.rater.first_name} {r.rater.last_name}".strip() or r.rater.username
            reviews.append({
                "id": r.id,
                "score": r.score,
                "comment": r.comment,
                "from": name,
                "load": r.trip.load.title if r.trip and r.trip.load else "",
                "created_at": r.created_at.isoformat(),
            })
        # Worked out from the ratings themselves, so it's always current.
        total = sum(int(k) * v for k, v in counts.items())
        count = sum(counts.values())
        return Response({
            "average": round(total / count, 2) if count else 0.0,
            "count": count,
            "stars": counts,
            "reviews": reviews,
        })
