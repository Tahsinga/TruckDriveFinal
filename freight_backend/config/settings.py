import sys
import os
from pathlib import Path
from datetime import timedelta
import platform

# Build paths inside the project like this: BASE_DIR / 'subdir'.
BASE_DIR = Path(__file__).resolve().parent.parent

from dotenv import load_dotenv

# Load .env from the project root so settings are consistent regardless of cwd.
load_dotenv(dotenv_path=BASE_DIR / ".env")

def _env_str(name, default=""):
    value = os.environ.get(name, default)
    if value is None:
        return default
    value = str(value).strip()
    if value.lower() in {"", "none", "null", "undefined"}:
        return default
    return value

def _env_bool(name, default=False):
    value = _env_str(name, str(default))
    return value.lower() in {"true", "1", "yes", "y"}

# --- Security -------------------------------------------------------------
# DEBUG must be an explicit opt-in via env var -- it used to be tied to the
# host OS (`DEBUG = WINDOWS`), which meant any Windows deployment silently
# ran with full debug tracebacks (stack traces, settings, SECRET_KEY) exposed
# to anyone who could trigger a 500. Defaults to False (production-safe).
DEBUG = _env_bool("DJANGO_DEBUG", False)

SECRET_KEY = os.environ.get(
    "DJANGO_SECRET_KEY", "dev-insecure-change-me-in-production-please"
)

# Wildcard host is only acceptable while DEBUG is on (local dev). In
# production, DJANGO_ALLOWED_HOSTS must be set explicitly or Django refuses
# the request -- silently falling back to "*" here would reopen host-header
# attacks the moment someone forgets to set the env var.
ALLOWED_HOSTS = os.environ.get(
    "DJANGO_ALLOWED_HOSTS", "*" if DEBUG else ""
).split(",")

# --- Production HTTPS hardening --------------------------------------------
# Off by default so this can't change behavior on a server that isn't
# terminating TLS yet. Set DJANGO_USE_HTTPS=true once the domain has a real
# cert and the reverse proxy forwards `X-Forwarded-Proto: https` -- turning
# this on before that's true will infinite-redirect-loop every request.
USE_HTTPS = _env_bool("DJANGO_USE_HTTPS", False)

if USE_HTTPS:
    SECURE_SSL_REDIRECT = True
    SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
    SESSION_COOKIE_SECURE = True
    CSRF_COOKIE_SECURE = True
    # Start low and raise once confirmed stable -- a wrong HSTS value is
    # painful to undo (browsers cache it for the full duration).
    SECURE_HSTS_SECONDS = 60 * 60 * 24 * 7  # 1 week
    SECURE_HSTS_INCLUDE_SUBDOMAINS = False
    SECURE_HSTS_PRELOAD = False

# Needed for admin/session-based POSTs (login, any form) once served over
# HTTPS behind a real domain -- Django rejects the CSRF token otherwise
# because the request's Origin won't match. Comma-separated full origins,
# e.g. https://api.yourdomain.com
CSRF_TRUSTED_ORIGINS = [
    o for o in _env_str("DJANGO_CSRF_TRUSTED_ORIGINS").split(",") if o
]

EMAIL_BACKEND = _env_str(
    'EMAIL_BACKEND', 'django.core.mail.backends.smtp.EmailBackend'
)
EMAIL_HOST = _env_str('EMAIL_HOST')
EMAIL_PORT = int(_env_str('EMAIL_PORT', '587') or 587)
EMAIL_USE_TLS = _env_bool('EMAIL_USE_TLS', True)
EMAIL_USE_SSL = _env_bool('EMAIL_USE_SSL', False)
EMAIL_HOST_USER = _env_str('EMAIL_HOST_USER')
EMAIL_HOST_PASSWORD = _env_str('EMAIL_HOST_PASSWORD')
DEFAULT_FROM_EMAIL = _env_str('DEFAULT_FROM_EMAIL', 'no-reply@truckrequest.local')

if not EMAIL_HOST or not EMAIL_HOST_USER or not EMAIL_HOST_PASSWORD:
    EMAIL_BACKEND = _env_str(
        'EMAIL_BACKEND', 'django.core.mail.backends.console.EmailBackend'
    ) or 'django.core.mail.backends.console.EmailBackend'

# Path to a Firebase service-account JSON key, used by notifications/fcm.py
# to send push notifications. Leave unset in local dev -- pushes are then
# skipped with a logged warning instead of failing.
FIREBASE_CREDENTIALS_PATH = _env_str('FIREBASE_CREDENTIALS_PATH')

# --- Applications ---------------------------------------------------------
INSTALLED_APPS = [
    # Must be first: replaces `runserver` with Daphne's ASGI server so the
    # dev server also serves WebSockets (/ws/...). Without it runserver is
    # HTTP-only and every WebSocket handshake gets a 404.
    "daphne",
    "jazzmin",
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
    # Third party
    "channels",
    "rest_framework",
    "rest_framework_simplejwt",
    "corsheaders",
    "django_filters",
    # Local
    "accounts",
    "marketplace.apps.MarketplaceConfig",
    "calling",
    "messaging",
    "notifications",
    "verification",
]

MIDDLEWARE = [
    "corsheaders.middleware.CorsMiddleware",
    "django.middleware.security.SecurityMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
]

ROOT_URLCONF = "config.urls"

TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "DIRS": [BASE_DIR / "templates",BASE_DIR / 'config' / 'templates'],
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.debug",
                "django.template.context_processors.request",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
            ],
        },
    },
]
CHANNEL_LAYERS = {
    "default": {
        "BACKEND": "channels.layers.InMemoryChannelLayer",
    },
}

WSGI_APPLICATION = "config.wsgi.application"
ASGI_APPLICATION = "config.asgi.application"

current_platform = platform.system()
LINUX = current_platform == "Linux"
WINDOWS = current_platform == "Windows"

# --- Database -------------------------------------------------------------
# Linux is treated as "the production server" (postgres); everything else
# (Windows, macOS/Darwin, ...) is treated as a local dev machine (sqlite).
# This used to only check WINDOWS explicitly, so DATABASES was left
# undefined -- and Django would crash on startup -- on any other non-Linux
# OS, macOS included.

if not LINUX:
    DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.sqlite3",
        "NAME": BASE_DIR / "db.sqlite3",
        }
        }
else:
    # Credentials come from the environment only -- this file is committed
    # to a public repo, so a literal password here is a leaked password.
    # DJANGO_DB_PASSWORD (and the others, if you need to override them) must
    # be set in the server's .env / environment.
    #
    # NAME default below was just renamed admin_truckdrive -> admin_truckrequest
    # to match the app's real name. The ACTUAL Postgres database on the
    # production server is still called admin_truckdrive until you rename it
    # there too (or set DJANGO_DB_NAME=admin_truckdrive in the server's .env
    # in the meantime) -- until one of those happens, deploying this as-is
    # will fail to connect.
    DATABASES = {
        'default': {
            'ENGINE': 'django.db.backends.postgresql',
           'NAME': _env_str('DJANGO_DB_NAME', 'admin_truckrequest'),
           'USER': _env_str('DJANGO_DB_USER', 'admin_tigerweb'),
           'PASSWORD': _env_str('DJANGO_DB_PASSWORD'),
           'HOST': _env_str('DJANGO_DB_HOST', 'localhost'),
           'PORT': _env_str('DJANGO_DB_PORT', '5432'),
        }
    }

# --- Auth -----------------------------------------------------------------
AUTH_USER_MODEL = "accounts.User"

AUTH_PASSWORD_VALIDATORS = [
    {"NAME": "django.contrib.auth.password_validation.UserAttributeSimilarityValidator"},
    {"NAME": "django.contrib.auth.password_validation.MinimumLengthValidator"},
    {"NAME": "django.contrib.auth.password_validation.CommonPasswordValidator"},
    {"NAME": "django.contrib.auth.password_validation.NumericPasswordValidator"},
]

# --- DRF + JWT ------------------------------------------------------------
REST_FRAMEWORK = {
    "DEFAULT_AUTHENTICATION_CLASSES": (
        "rest_framework_simplejwt.authentication.JWTAuthentication",
    ),
    "DEFAULT_PERMISSION_CLASSES": (
        "rest_framework.permissions.IsAuthenticated",
    ),
    "DEFAULT_FILTER_BACKENDS": (
        "django_filters.rest_framework.DjangoFilterBackend",
        "rest_framework.filters.OrderingFilter",
        "rest_framework.filters.SearchFilter",
    ),
    "DEFAULT_PAGINATION_CLASS": "rest_framework.pagination.PageNumberPagination",
    "PAGE_SIZE": 20,
    # Nothing was rate-limited before this -- login, OTP verify/resend, and
    # password reset could all be brute-forced with unlimited requests.
    # "auth" is applied explicitly to those views (see accounts/views.py);
    # the anon/user rates are a general backstop for everything else.
    "DEFAULT_THROTTLE_CLASSES": (
        "rest_framework.throttling.AnonRateThrottle",
        "rest_framework.throttling.UserRateThrottle",
        "rest_framework.throttling.ScopedRateThrottle",
    ),
    "DEFAULT_THROTTLE_RATES": {
        "anon": "60/min",
        "user": "120/min",
        "auth": "10/min",
        "track": "30/min",
    },
}

SIMPLE_JWT = {
    "ACCESS_TOKEN_LIFETIME": timedelta(hours=12),
    "REFRESH_TOKEN_LIFETIME": timedelta(days=30),
    "ROTATE_REFRESH_TOKENS": True,
}

# --- CORS -------------------------------------------------------------
# Wide open only in local dev (DEBUG). Production must set
# DJANGO_CORS_ALLOWED_ORIGINS to a comma-separated list of real origins --
# this used to be True unconditionally regardless of environment.
CORS_ALLOW_ALL_ORIGINS = DEBUG
if not DEBUG:
    CORS_ALLOWED_ORIGINS = [
        o for o in _env_str("DJANGO_CORS_ALLOWED_ORIGINS").split(",") if o
    ]

# --- I18N / TZ ------------------------------------------------------------
LANGUAGE_CODE = "en-us"
TIME_ZONE = "Africa/Harare"
USE_I18N = True
USE_TZ = True

# --- Static / Media -------------------------------------------------------
STATIC_URL = "/static/"
STATIC_ROOT = BASE_DIR / "staticfiles"
MEDIA_URL = "/media/"
MEDIA_ROOT = BASE_DIR / "media"
# Identity documents, face scans and truck photos. Kept outside MEDIA_ROOT so
# the web server can never hand them out; only login-checked views send them.
PRIVATE_MEDIA_ROOT = _env_str("PRIVATE_MEDIA_ROOT", str(BASE_DIR / "private_media"))
# Unverified accounts can't post loads, bid, or show up to shippers. Off while
# running the test suite so older tests needn't verify every user.
REQUIRE_VERIFICATION = _env_bool("REQUIRE_VERIFICATION", "test" not in sys.argv)
# AI first look at verification photos. The key lives only in the server's .env;
# without one the console simply doesn't offer the check. Models are tried in order.
GEMINI_API_KEY = _env_str("GEMINI_API_KEY")
# A clear pass from the AI check approves the account without waiting for an admin.
AI_AUTO_APPROVE = _env_bool("AI_AUTO_APPROVE", True)
GEMINI_MODELS = [m.strip() for m in _env_str(
    "GEMINI_MODELS", "gemini-3.5-flash,gemini-3.5-flash-lite,gemini-flash-lite-latest"
).split(",") if m.strip()]

DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"
JAZZMIN_SETTINGS = {
    # Branding
    "site_title": "TruckRequest Admin",
    "site_header": "TruckRequest",
    "site_brand": "TruckRequest",
    "welcome_sign": "Welcome to TruckRequest Control Panel",
    "copyright": "TigerWeb © 2024",
    "search_model": ["accounts.User"],
    "custom_css": "admin/css/custom_admin.css",
    # Top navigation bar links
    "topmenu_links": [
        {"name": "Dashboard", "url": "admin:index", "permissions": ["accounts.view_user"]},
        {"name": "View Site", "url": "/", "new_window": True},
        {"app": "accounts"},
        {"app": "marketplace"},
        {"app": "messaging"},
    ],

    # User dropdown (top right)
    "usermenu_links": [
        {"name": "My Profile", "model": "accounts.user"},
    ],

    # Sidebar
    "show_sidebar": True,
    "navigation_expanded": True,
    "hide_apps": [],
    "hide_models": [],
    "order_with_respect_to": [
        "auth",
        "accounts",
        "marketplace",
        "messaging",
        "calling",
        "notifications",
    ],

    # Custom sidebar links per app
    "custom_links": {},

    # Icons — Font Awesome 5
    "icons": {
        "auth": "fas fa-shield-alt",
        "auth.user": "fas fa-user-circle",
        "auth.Group": "fas fa-layer-group",
        "accounts": "fas fa-users",
        "accounts.user": "fas fa-user-circle",
        "marketplace": "fas fa-truck-moving",
        "messaging": "fas fa-comments",
        "calling": "fas fa-phone",
        "notifications": "fas fa-bell",
    },
    "default_icon_parents": "fas fa-folder",
    "default_icon_children": "fas fa-dot-circle",

    # Misc
    "related_modal_active": True,
    "show_ui_builder": False,  # set True temporarily if you want to tweak live
    "changeform_format": "horizontal_tabs",
    "changeform_format_overrides": {
        "accounts.user": "collapsible",
        "auth.group": "vertical_tabs",
    },
    "language_chooser": False,
}

JAZZMIN_UI_TWEAKS = {
    # Text sizes
    "navbar_small_text": False,
    "footer_small_text": True,
    "body_small_text": False,
    "brand_small_text": False,

    # Navbar
    "brand_colour": False,          # we override via custom CSS below
    "accent": "accent-success",     # green accent on active items
    "navbar": "navbar-white navbar-light",  # white top bar
    "no_navbar_border": False,
    "navbar_fixed": True,

    # Layout
    "layout_boxed": False,
    "footer_fixed": False,
    "sidebar_fixed": True,

    # Sidebar — light with green accents
    "sidebar": "sidebar-light-success",
    "sidebar_nav_small_text": False,
    "sidebar_disable_expand": False,
    "sidebar_nav_child_indent": True,
    "sidebar_nav_compact_style": False,
    "sidebar_nav_legacy_style": False,
    "sidebar_nav_flat_style": False,

    # Theme
    "theme": "flatly",              # flatly has a clean green (#2ecc71) palette
    "default_theme_mode": "auto",

    # Buttons
    "button_classes": {
        "primary": "btn-success",
        "secondary": "btn-outline-success",
        "info": "btn-info",
        "warning": "btn-warning",
        "danger": "btn-danger",
        "success": "btn-success",
    },

    # Action buttons on list pages
    "actions_sticky_top": True,
}
# --- Logging ----------------------------------------------------------------
# Django's default logging only sends request-error tracebacks to the console
# when DEBUG=True, and mail_admins is a silent no-op without ADMINS configured
# -- so in production (DEBUG=False here) unhandled 500s were logged nowhere.
LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "handlers": {
        "console": {
            "class": "logging.StreamHandler",
        },
    },
    "loggers": {
        "django": {
            "handlers": ["console"],
            "level": "INFO",
        },
        "django.request": {
            "handlers": ["console"],
            "level": "ERROR",
            "propagate": False,
        },
    },
}
