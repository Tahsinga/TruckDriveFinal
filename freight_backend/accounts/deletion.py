"""Deleting an account for good, from the admin console.

Almost everything hangs off the user with on_delete=CASCADE, so a delete also
removes their loads, trips (both sides of each), payments and ratings. This
says what will go, refuses while money or a trip is still in progress, and
removes the account's files too, which the database delete leaves behind.
"""
import logging

from django.contrib.auth import get_user_model
from django.db import transaction
from django.db.models import Q

from marketplace.models import Load, Payment, Rating, Trip
from verification.models import IdentityPhoto, VehiclePhoto

log = logging.getLogger(__name__)
User = get_user_model()

OPEN_TRIPS = [Trip.Status.ASSIGNED, Trip.Status.PICKED_UP, Trip.Status.IN_TRANSIT, Trip.Status.DELIVERED]
OPEN_PAYMENTS = [Payment.Status.PENDING, Payment.Status.ESCROW]


def _trips(user):
    return Trip.objects.filter(Q(driver=user) | Q(load__shipper=user)).distinct()


def impact(user, admin):
    trips = _trips(user)
    blocked = ""
    if user.pk == admin.pk:
        blocked = "You can't delete your own account."
    elif trips.filter(status__in=OPEN_TRIPS).exists():
        blocked = "They have a trip in progress. Finish or cancel it first, or suspend them instead."
    elif Payment.objects.filter(trip__in=trips, status__in=OPEN_PAYMENTS).exists():
        blocked = "A payment for one of their trips is still pending or held in escrow. Settle it first, or suspend them instead."
    return {
        "blocked": blocked,
        "loads": Load.objects.filter(shipper=user).count(),
        "trips": trips.count(),
        "payments": Payment.objects.filter(trip__in=trips).count(),
        "vehicles": user.vehicles.count(),
        "ratings": Rating.objects.filter(Q(rater=user) | Q(ratee=user) | Q(trip__in=trips)).count(),
    }


def _files(user):
    trips = _trips(user)
    fields = [user.national_id_image, user.license_image]
    fields += [v.image for v in user.vehicles.all()]
    fields += [l.image for l in Load.objects.filter(shipper=user)]
    for trip in trips.select_related("pod"):
        pod = getattr(trip, "pod", None)
        if pod is not None:
            fields += [pod.photo, pod.signature]
    fields += [p.image for p in IdentityPhoto.objects.filter(user=user)]
    fields += [p.image for p in VehiclePhoto.objects.filter(vehicle__owner=user)]
    return [(f.storage, f.name) for f in fields if f and f.name]


def delete_account(user):
    from marketplace.admin_api import recompute_user_rating

    files = _files(user)
    trips = _trips(user)
    # People who were rated on these trips: their averages change.
    others = set(Rating.objects.filter(trip__in=trips).exclude(ratee=user).values_list("ratee_id", flat=True))
    others |= set(Rating.objects.filter(rater=user).values_list("ratee_id", flat=True))
    others.discard(user.pk)
    with transaction.atomic():
        user.delete()
        for other in User.objects.filter(pk__in=others):
            recompute_user_rating(other)

    def remove_files():
        for storage, name in files:
            try:
                storage.delete(name)
            except Exception:
                log.warning("Could not delete %s", name)
    transaction.on_commit(remove_files)
