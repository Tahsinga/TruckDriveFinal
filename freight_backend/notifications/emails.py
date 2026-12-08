from django.core.mail import EmailMultiAlternatives
from django.template.loader import render_to_string
from django.utils.html import strip_tags
from django.conf import settings
import threading


def send_email_async(subject, template_name, context, recipient_list):
    """
    Renders an HTML template and sends it in a background thread
    so it doesn't block the request/response cycle.
    """
    def _send():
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

    thread = threading.Thread(target=_send)
    thread.start()