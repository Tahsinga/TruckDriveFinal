"""Admin-dashboard endpoints (mounted under /api/admin/): payments/escrow,
ratings moderation, the live operations map, and announcements."""

from django.db.models import Count, Max, Q, Sum
from rest_framework import mixins, serializers, status, viewsets
from rest_framework.decorators import action
from rest_framework.response import Response
from rest_framework.views import APIView

from accounts.models import User
from accounts.serializers import UserSerializer
from notifications.models import Announcement, Notification
from notifications.utils import send_bulk_notification, send_user_notification
from messaging.services import post_announcement

from .models import Payment, Rating, Trip
from .permissions import IsAdmin
from .views import ACTIVE_TRIP_STATUSES, _DRIVER_PRESENCE, live_driver_presence


def recompute_user_rating(user):
    """Rolling star average from the ratings someone has received."""
    agg = user.ratings_received.aggregate(total=Sum("score"), n=Count("id"))
    user.rating_count = agg["n"] or 0
    user.rating_avg = round((agg["total"] or 0) / user.rating_count, 2) if user.rating_count else 0
    user.save(update_fields=["rating_avg", "rating_count"])
    row = _DRIVER_PRESENCE.get(user.id)       # the map shows the new average straight away
    if row is not None:
        row["rating_avg"] = float(user.rating_avg)
        row["rating_count"] = user.rating_count


# ---- Payments / escrow ---------------------------------------------------

class AdminPaymentSerializer(serializers.ModelSerializer):
    trip_id = serializers.IntegerField(source="trip.id", read_only=True)
    trip_status = serializers.CharField(source="trip.status", read_only=True)
    tracking_code = serializers.CharField(source="trip.tracking_code", read_only=True)
    load_title = serializers.CharField(source="trip.load.title", read_only=True)
    shipper = UserSerializer(source="trip.load.shipper", read_only=True)
    driver = UserSerializer(source="trip.driver", read_only=True)

    class Meta:
        model = Payment
        fields = (
            "id", "amount", "method", "status", "reference", "created_at",
            "trip_id", "trip_status", "tracking_code", "load_title", "shipper", "driver",
        )


class AdminPaymentViewSet(viewsets.ReadOnlyModelViewSet):
    """GET /api/admin/payments/?status=&method=&search=
    GET /api/admin/payments/summary/
    POST /api/admin/payments/<id>/release/ | refund/"""

    permission_classes = [IsAdmin]
    serializer_class = AdminPaymentSerializer

    def get_queryset(self):
        qs = Payment.objects.select_related(
            "trip", "trip__load", "trip__load__shipper", "trip__driver"
        ).order_by("-created_at")
        p = self.request.query_params
        if p.get("status"):
            qs = qs.filter(status=p["status"])
        if p.get("method"):
            qs = qs.filter(method=p["method"])
        if p.get("search"):
            t = p["search"].strip()
            qs = qs.filter(
                Q(reference__icontains=t) | Q(trip__tracking_code__icontains=t)
                | Q(trip__load__title__icontains=t)
                | Q(trip__driver__username__icontains=t) | Q(trip__driver__first_name__icontains=t)
                | Q(trip__load__shipper__username__icontains=t)
                | Q(trip__load__shipper__company_name__icontains=t)
            )
        return qs

    @action(detail=False, methods=["get"])
    def summary(self, request):
        rows = Payment.objects.values("status").annotate(total=Sum("amount"), count=Count("id"))
        out = {s: {"total": "0.00", "count": 0} for s, _ in Payment.Status.choices}
        for r in rows:
            out[r["status"]] = {"total": str(r["total"] or 0), "count": r["count"]}
        return Response(out)

    def _settle(self, request, new_status, allowed, verb):
        payment = self.get_object()
        if payment.status not in allowed:
            return Response(
                {"detail": f"Only a payment that is {' or '.join(allowed)} can be {verb}."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        payment.status = new_status
        payment.save(update_fields=["status"])
        trip = payment.trip
        note = f"${payment.amount} for '{trip.load.title}' was {verb} by TruckRequest."
        for user in (trip.driver, trip.load.shipper):
            try:
                send_user_notification(
                    user=user, title=f"Payment {verb}", message=note,
                    notification_type=Notification.NotificationType.SYSTEM,
                    data={"trip_id": trip.id, "payment_id": payment.id, "important": True},
                )
            except Exception:
                pass
        return Response(self.get_serializer(payment).data)

    @action(detail=True, methods=["post"])
    def release(self, request, pk=None):
        """Pay the driver out of escrow (e.g. the shipper never confirmed)."""
        return self._settle(request, Payment.Status.RELEASED, [Payment.Status.ESCROW], "released")

    @action(detail=True, methods=["post"])
    def refund(self, request, pk=None):
        """Give the money back to the shipper (e.g. a dispute)."""
        return self._settle(request, Payment.Status.REFUNDED,
                            [Payment.Status.ESCROW, Payment.Status.PENDING], "refunded")


# ---- Ratings / reviews -------------------------------------------------

class AdminRatingSerializer(serializers.ModelSerializer):
    rater = UserSerializer(read_only=True)
    ratee = UserSerializer(read_only=True)
    load_title = serializers.CharField(source="trip.load.title", read_only=True)

    class Meta:
        model = Rating
        fields = ("id", "trip", "load_title", "rater", "ratee", "score", "comment", "created_at")


class AdminRatingViewSet(mixins.ListModelMixin, mixins.DestroyModelMixin, viewsets.GenericViewSet):
    """GET /api/admin/ratings/?score=&search=   DELETE /api/admin/ratings/<id>/
    Deleting one (e.g. abusive) recomputes the person's average."""

    permission_classes = [IsAdmin]
    serializer_class = AdminRatingSerializer

    def get_queryset(self):
        qs = Rating.objects.select_related("rater", "ratee", "trip__load").order_by("-created_at")
        p = self.request.query_params
        if p.get("score"):
            qs = qs.filter(score=p["score"])
        if p.get("search"):
            t = p["search"].strip()
            qs = qs.filter(
                Q(comment__icontains=t) | Q(trip__load__title__icontains=t)
                | Q(rater__username__icontains=t) | Q(ratee__username__icontains=t)
                | Q(rater__company_name__icontains=t) | Q(ratee__company_name__icontains=t)
                | Q(ratee__first_name__icontains=t) | Q(rater__first_name__icontains=t)
            )
        return qs

    def perform_destroy(self, instance):
        ratee = instance.ratee
        instance.delete()
        recompute_user_rating(ratee)


# ---- Live operations map ------------------------------------------------

class AdminLiveView(APIView):
    """GET /api/admin/live/ -> online drivers + trips in progress, with positions."""

    permission_classes = [IsAdmin]

    def get(self, request):
        rows = [r for r in list(_DRIVER_PRESENCE.values()) if live_driver_presence(r)]
        users = {u.id: u for u in User.objects.filter(id__in=[r["id"] for r in rows])}
        busy = dict(
            Trip.objects.filter(driver_id__in=users.keys(), status__in=ACTIVE_TRIP_STATUSES)
            .values_list("driver_id", "id")
        )
        drivers = []
        for r in rows:
            u = users.get(r["id"])
            if u is None:
                continue
            drivers.append({
                "id": u.id, "lat": r["lat"], "lng": r["lng"],
                "name": (f"{u.first_name} {u.last_name}".strip() or u.company_name or u.username),
                "phone": u.phone, "rating_avg": r.get("rating_avg", 0),
                "updated_at": r["updated_at"], "trip_id": busy.get(u.id),
            })

        trips = [_trip_row(t) for t in _trips_qs().filter(status__in=ACTIVE_TRIP_STATUSES)]
        return Response({"drivers": drivers, "trips": trips})


def _person(u):
    return {"id": u.id, "phone": u.phone,
            "name": f"{u.first_name} {u.last_name}".strip() or u.company_name or u.username}


def _trips_qs():
    return (Trip.objects.select_related("load", "load__shipper", "driver")
            .annotate(last_ping=Max("pings__timestamp")).order_by("-id"))


def _trip_row(t):
    return {
        "id": t.id, "status": t.status, "tracking_code": t.tracking_code,
        "title": t.load.title, "origin": t.load.origin, "destination": t.load.destination,
        "origin_lat": t.load.origin_lat, "origin_lng": t.load.origin_lng,
        "dest_lat": t.load.dest_lat, "dest_lng": t.load.dest_lng,
        "lat": t.current_lat, "lng": t.current_lng, "last_ping": t.last_ping,
        "created_at": t.created_at, "driver": _person(t.driver), "shipper": _person(t.load.shipper),
    }


class AdminTripSearchView(APIView):
    """GET /api/admin/trips/?search=&scope=active|all  -> up to 100 trips, newest
    first, with the coordinates the live map needs to draw each one."""

    permission_classes = [IsAdmin]

    def get(self, request):
        qs = _trips_qs()
        p = request.query_params
        if p.get("scope", "active") == "active":
            qs = qs.filter(status__in=ACTIVE_TRIP_STATUSES)
        t = (p.get("search") or "").strip()
        if t:
            q = (Q(load__title__icontains=t) | Q(load__origin__icontains=t)
                 | Q(load__destination__icontains=t) | Q(tracking_code__icontains=t)
                 | Q(status__icontains=t.replace(" ", "_"))
                 | Q(driver__username__icontains=t) | Q(driver__first_name__icontains=t)
                 | Q(driver__last_name__icontains=t) | Q(driver__phone__icontains=t)
                 | Q(load__shipper__username__icontains=t)
                 | Q(load__shipper__company_name__icontains=t))
            if t.lstrip("#").isdigit():
                q |= Q(id=int(t.lstrip("#")))
            qs = qs.filter(q)
        total = qs.count()
        return Response({"count": total, "results": [_trip_row(x) for x in qs[:100]]})


# ---- Announcements ------------------------------------------------------

AUDIENCE_ROLES = {
    "drivers": ["driver", "fleet_owner"],
    "shippers": ["shipper"],
    "everyone": ["driver", "fleet_owner", "shipper"],
}


class AnnouncementSerializer(serializers.ModelSerializer):
    sent_by = UserSerializer(read_only=True)

    class Meta:
        model = Announcement
        fields = ("id", "title", "message", "audience", "sent_by", "recipients", "created_at")
        read_only_fields = ("sent_by", "recipients", "created_at")

    def validate_title(self, v):
        v = v.strip()
        if not v:
            raise serializers.ValidationError("Enter a title.")
        return v

    def validate_message(self, v):
        v = v.strip()
        if not v:
            raise serializers.ValidationError("Enter a message.")
        return v


class AdminAnnouncementViewSet(mixins.ListModelMixin, mixins.CreateModelMixin, viewsets.GenericViewSet):
    """GET /api/admin/announcements/  POST {title, message, audience}
    Sends a push + in-app notification to every active user in the audience,
    flagged important so phones show it on the high-priority channel."""

    permission_classes = [IsAdmin]
    serializer_class = AnnouncementSerializer
    queryset = Announcement.objects.select_related("sent_by")

    def perform_create(self, serializer):
        audience = serializer.validated_data["audience"]
        users = User.objects.filter(role__in=AUDIENCE_ROLES[audience], is_active=True)
        ann = serializer.save(sent_by=self.request.user)
        ann.recipients = send_bulk_notification(
            users, ann.title, ann.message, Notification.NotificationType.SYSTEM,
            data={"kind": "announcement", "announcement_id": ann.id, "important": True},
        )
        ann.save(update_fields=["recipients"])
        # Also post it in each person's "TruckRequest Support" chat, so it
        # stays in their Messages after the notification is dismissed.
        post_announcement(self.request.user, users, ann.title, ann.message)
