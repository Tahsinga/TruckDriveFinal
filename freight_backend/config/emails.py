"""
Centralized email utility for innTruck.

Usage:
    from core.emails import send_driver_approved, send_load_matched, ...

All sends happen in a background thread so they never block the
request/response cycle. For production scale, swap send_email_async's
internals for a Celery task instead of threading.Thread.
"""

import threading
import logging

from django.core.mail import EmailMultiAlternatives
from django.template.loader import render_to_string
from django.utils.html import strip_tags
from django.conf import settings

logger = logging.getLogger(__name__)


def display_name(user):
    """What to call someone in an email: first name, else username."""
    return (user.first_name or user.username or "there").strip()


def send_email_async(subject, template_name, context, recipient_list):
    """
    Core sender. Renders an HTML template, builds a plaintext fallback,
    and sends in a background thread.
    """

    def _send():
        try:
            html_content = render_to_string(template_name, context)
            text_content = strip_tags(html_content)

            msg = EmailMultiAlternatives(
                subject=subject,
                body=text_content,
                from_email=settings.DEFAULT_FROM_EMAIL,
                to=recipient_list,
            )
            msg.attach_alternative(html_content, "text/html")
            msg.send(fail_silently=False)
            logger.info("Email sent: %s -> %s", subject, recipient_list)
        except Exception:
            # Don't let a background thread crash silently without a trace.
            logger.exception("Failed to send email: %s -> %s", subject, recipient_list)

    thread = threading.Thread(target=_send)
    thread.start()


# ---------------------------------------------------------------------------
# ACCOUNT VERIFICATION (drivers and shippers)
# ---------------------------------------------------------------------------

def _send_verification(user, subject, template, **extra):
    if not user.email:
        return
    send_email_async(
        subject=subject,
        template_name=f"emails/{template}.html",
        context={"user_name": display_name(user), "is_driver": user.is_driver, **extra},
        recipient_list=[user.email],
    )


def send_verification_received(user):
    _send_verification(user, "We received your details", "verification_received")


def send_verification_first_check(user, items):
    """The automatic first check of a shipper's documents: what to fix, if anything."""
    _send_verification(
        user,
        "Please check your innTruck documents" if items else "Your documents look good so far",
        "verification_first_check", items=items,
    )


def send_verification_approved(user):
    _send_verification(user, "Your innTruck account is approved", "verification_approved")


def send_verification_rejected(user, reason):
    _send_verification(
        user, "Please fix your innTruck details", "verification_rejected", reason=reason
    )


# ---------------------------------------------------------------------------
# DRIVER LIFECYCLE
# ---------------------------------------------------------------------------

def send_driver_welcome(driver):
    send_email_async(
        subject="Welcome to innTruck",
        template_name="emails/driver_welcome.html",
        context={"driver_name": driver.name},
        recipient_list=[driver.email],
    )


def send_driver_verification_submitted(driver):
    send_email_async(
        subject="We've received your driver verification",
        template_name="emails/driver_verification_submitted.html",
        context={"driver_name": driver.name},
        recipient_list=[driver.email],
    )


def send_driver_approved(driver):
    send_email_async(
        subject="Your driver account has been approved",
        template_name="emails/driver_approved.html",
        context={"driver_name": driver.name},
        recipient_list=[driver.email],
    )


def send_driver_rejected(driver, reason=""):
    send_email_async(
        subject="Update on your driver verification",
        template_name="emails/driver_rejected.html",
        context={"driver_name": driver.name, "reason": reason},
        recipient_list=[driver.email],
    )


def send_document_expiring(driver, document_name, expiry_date):
    send_email_async(
        subject=f"Your {document_name} is expiring soon",
        template_name="emails/document_expiring.html",
        context={
            "driver_name": driver.name,
            "document_name": document_name,
            "expiry_date": expiry_date,
        },
        recipient_list=[driver.email],
    )


# ---------------------------------------------------------------------------
# SHIPPER LIFECYCLE
# ---------------------------------------------------------------------------

def send_shipper_welcome(shipper):
    send_email_async(
        subject="Welcome to innTruck",
        template_name="emails/shipper_welcome.html",
        context={"shipper_name": shipper.name},
        recipient_list=[shipper.email],
    )


def send_shipper_verified(shipper):
    send_email_async(
        subject="Your shipper account is verified",
        template_name="emails/shipper_verified.html",
        context={"shipper_name": shipper.name},
        recipient_list=[shipper.email],
    )


def send_shipper_rejected(shipper, reason=""):
    send_email_async(
        subject="Update on your shipper verification",
        template_name="emails/shipper_rejected.html",
        context={"shipper_name": shipper.name, "reason": reason},
        recipient_list=[shipper.email],
    )


# ---------------------------------------------------------------------------
# LOAD / TRIP LIFECYCLE
# ---------------------------------------------------------------------------

def send_load_matched(driver, load):
    """Email as a backup channel — push/FCM should be primary for this one."""
    send_email_async(
        subject="New load available for you",
        template_name="emails/load_matched.html",
        context={
            "driver_name": driver.name,
            "load_id": load.id,
            "pickup": load.pickup_location,
            "dropoff": load.dropoff_location,
        },
        recipient_list=[driver.email],
    )


def send_load_accepted(shipper, load, driver):
    send_email_async(
        subject=f"Your load #{load.id} has been accepted",
        template_name="emails/load_accepted.html",
        context={
            "shipper_name": shipper.name,
            "load_id": load.id,
            "driver_name": driver.name,
        },
        recipient_list=[shipper.email],
    )


def send_trip_started(shipper, load):
    send_email_async(
        subject=f"Trip started for load #{load.id}",
        template_name="emails/trip_started.html",
        context={"shipper_name": shipper.name, "load_id": load.id},
        recipient_list=[shipper.email],
    )


def send_trip_completed(shipper, load, proof_url=None):
    send_email_async(
        subject=f"Load #{load.id} delivered",
        template_name="emails/trip_completed.html",
        context={
            "shipper_name": shipper.name,
            "load_id": load.id,
            "proof_url": proof_url,
        },
        recipient_list=[shipper.email],
    )


def send_load_cancelled(recipient, load, cancelled_by="the other party"):
    send_email_async(
        subject=f"Load #{load.id} has been cancelled",
        template_name="emails/load_cancelled.html",
        context={
            "recipient_name": getattr(recipient, "name", ""),
            "load_id": load.id,
            "cancelled_by": cancelled_by,
        },
        recipient_list=[recipient.email],
    )


# ---------------------------------------------------------------------------
# PAYMENTS
# ---------------------------------------------------------------------------

def send_payment_received(shipper, load, amount, currency="USD"):
    send_email_async(
        subject=f"Payment received for load #{load.id}",
        template_name="emails/payment_received.html",
        context={
            "shipper_name": shipper.name,
            "load_id": load.id,
            "amount": amount,
            "currency": currency,
        },
        recipient_list=[shipper.email],
    )


def send_payment_released(driver, load, amount, currency="USD"):
    send_email_async(
        subject=f"Payment released for load #{load.id}",
        template_name="emails/payment_released.html",
        context={
            "driver_name": driver.name,
            "load_id": load.id,
            "amount": amount,
            "currency": currency,
        },
        recipient_list=[driver.email],
    )


def send_payment_failed(recipient, load, amount, currency="USD", reason=""):
    send_email_async(
        subject=f"Payment issue for load #{load.id}",
        template_name="emails/payment_failed.html",
        context={
            "recipient_name": getattr(recipient, "name", ""),
            "load_id": load.id,
            "amount": amount,
            "currency": currency,
            "reason": reason,
        },
        recipient_list=[recipient.email],
    )


def send_payment_dispute_raised(recipient, load):
    send_email_async(
        subject=f"A dispute has been raised for load #{load.id}",
        template_name="emails/payment_dispute.html",
        context={
            "recipient_name": getattr(recipient, "name", ""),
            "load_id": load.id,
        },
        recipient_list=[recipient.email],
    )


# ---------------------------------------------------------------------------
# SECURITY / ACCOUNT
# ---------------------------------------------------------------------------

def send_password_reset(user, reset_url):
    send_email_async(
        subject="Reset your innTruck password",
        template_name="emails/password_reset.html",
        context={"user_name": display_name(user), "reset_url": reset_url},
        recipient_list=[user.email],
    )


def send_otp_verification(user, otp_code):
    send_email_async(
        subject="Your innTruck verification code",
        template_name="emails/otp_verification.html",
        context={"user_name": display_name(user), "otp_code": otp_code},
        recipient_list=[user.email],
    )


def send_new_device_login(user, device_info, location="Unknown location"):
    send_email_async(
        subject="New login to your innTruck account",
        template_name="emails/new_device_login.html",
        context={
            "user_name": getattr(user, "name", ""),
            "device_info": device_info,
            "location": location,
        },
        recipient_list=[user.email],
    )


def send_account_locked(user, reason="suspicious activity"):
    send_email_async(
        subject="Your innTruck account has been locked",
        template_name="emails/account_locked.html",
        context={"user_name": getattr(user, "name", ""), "reason": reason},
        recipient_list=[user.email],
    )


# ---------------------------------------------------------------------------
# ADMIN / OPERATIONAL
# ---------------------------------------------------------------------------

def send_admin_daily_digest(admin_emails, stats):
    """
    stats: dict, e.g. {
        'new_signups': 12,
        'pending_verifications': 4,
        'open_disputes': 1,
        'loads_posted': 20,
    }
    """
    send_email_async(
        subject="innTruck daily summary",
        template_name="emails/admin_daily_digest.html",
        context={"stats": stats},
        recipient_list=admin_emails,
    )


def send_low_driver_availability_alert(admin_emails, region):
    send_email_async(
        subject=f"Low driver availability in {region}",
        template_name="emails/low_driver_availability.html",
        context={"region": region},
        recipient_list=admin_emails,
    )
