"""Shared settings. Local configuration is loaded from backend/.env."""

import ipaddress
import os
from pathlib import Path
import re

from django.core.exceptions import ImproperlyConfigured
from dotenv import load_dotenv

BASE_DIR = Path(__file__).resolve().parent.parent
load_dotenv(BASE_DIR / ".env")


def limit_setting(name, default=None):
    """A count of at least 1. A blank value counts as unset."""
    raw = os.getenv(name, "").strip()
    if not raw:
        return default
    if not re.fullmatch(r"-?[0-9]+", raw) or int(raw) < 1:
        raise ImproperlyConfigured(f"{name} must be an integer of at least 1.")
    return int(raw)


DEBUG = os.getenv("DJANGO_DEBUG", "false").lower() == "true"
SECRET_KEY = os.getenv("DJANGO_SECRET_KEY", "")
if not SECRET_KEY:
    raise ImproperlyConfigured(
        "Set DJANGO_SECRET_KEY or copy backend/.env.example to backend/.env."
    )
if not DEBUG and SECRET_KEY == "dev-only-change-before-deployment":
    raise ImproperlyConfigured("Set a unique DJANGO_SECRET_KEY when DEBUG is false.")
ALLOWED_HOSTS = [
    host.strip()
    for host in os.getenv("DJANGO_ALLOWED_HOSTS", "localhost,127.0.0.1,[::1]").split(",")
    if host.strip()
]
INSTALLED_APPS = [
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
    "rest_framework",
    "rest_framework.authtoken",
    "solfege",
    "api",
]
MIDDLEWARE = [
    "solfege.errors.RequestMiddleware",
    "solfege.errors.ProxyPathMiddleware",
    "django.middleware.security.SecurityMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
]
# Only the URL scheme of that request's responses depends on this header.
SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
ROOT_URLCONF = "config.urls"
DEFAULT_EXCEPTION_REPORTER_FILTER = "solfege.exception_filters.AuthenticationExceptionReporterFilter"
TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "DIRS": [],
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.request",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
            ],
        },
    },
]
WSGI_APPLICATION = "config.wsgi.application"
ASGI_APPLICATION = "config.asgi.application"
# PostgreSQL is used in development and deployment; concurrency rules rely on its row/advisory locks.
DATABASES = {"default": {
    "ENGINE": "django.db.backends.postgresql",
    "NAME": os.getenv("POSTGRES_DB", "sori"),
    "USER": os.getenv("POSTGRES_USER", "sori"),
    "PASSWORD": os.getenv("POSTGRES_PASSWORD", ""),
    "HOST": os.getenv("POSTGRES_HOST", "localhost"),
    "PORT": os.getenv("POSTGRES_PORT", "5432"),
    "CONN_MAX_AGE": 0,
    "OPTIONS": {"connect_timeout": 10},
}}
AUTH_PASSWORD_VALIDATORS = [
    {"NAME": "django.contrib.auth.password_validation.MinimumLengthValidator"},
    {"NAME": "solfege.password_validation.LetterAndDigitPasswordValidator"},
]
# Future endpoints require authentication unless explicitly public, like health.
REST_FRAMEWORK = {
    "DEFAULT_AUTHENTICATION_CLASSES": ["solfege.authentication.BearerAuthentication"],
    "EXCEPTION_HANDLER": "solfege.errors.exception_handler",
    "DEFAULT_PERMISSION_CLASSES": ["rest_framework.permissions.IsAuthenticated"],
    "DEFAULT_RENDERER_CLASSES": ["rest_framework.renderers.JSONRenderer"],
}
LANGUAGE_CODE = "ko-kr"
TIME_ZONE = "Asia/Seoul"
USE_I18N = True
USE_TZ = True
STATIC_URL = "static/"
DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"

CONTENT_ROOT = BASE_DIR / "content"
MEDIA_ROOT = BASE_DIR / "media"
# Private images are served by authenticated views; MEDIA_URL is not registered as a public route.
MEDIA_URL = "/private-media/"
FILE_UPLOAD_MAX_MEMORY_SIZE = 1024 * 1024
FILE_UPLOAD_TEMP_DIR = BASE_DIR / ".tmp"
FILE_UPLOAD_TEMP_DIR.mkdir(exist_ok=True)
DATA_UPLOAD_MAX_MEMORY_SIZE = 11 * 1024 * 1024
OPENROUTER_API_KEY = os.getenv("OPENROUTER_API_KEY", "")
OPENROUTER_MODEL = os.getenv("OPENROUTER_MODEL", "openai/gpt-6.1-sol")
OPENROUTER_REASONING_EFFORT = os.getenv("OPENROUTER_REASONING_EFFORT", "medium")
AI_PROMPT_VERSION = "exam-single-v4-coach-b3-1"
AI_TIMEOUT_SECONDS = int(os.getenv("AI_TIMEOUT_SECONDS", "240"))
AI_MAX_OUTPUT_TOKENS = int(os.getenv("AI_MAX_OUTPUT_TOKENS", "16000"))
AI_FEEDBACK_RATINGS_ENABLED = os.getenv("AI_FEEDBACK_RATINGS_ENABLED", "true").lower() == "true"
AI_ENFORCE_CONSENT = os.getenv("AI_ENFORCE_CONSENT", "true").lower() == "true"
ACCOUNT_ENFORCE_SIGNUP_CONSENT = os.getenv("ACCOUNT_ENFORCE_SIGNUP_CONSENT", "true").lower() == "true"

# Kill switch for AI grading. false stops new exams and holds queued jobs until it is true again.
AI_GRADING_ENABLED = os.getenv("AI_GRADING_ENABLED", "true").lower() == "true"
AI_MAX_JOBS_PER_ATTEMPT = int(os.getenv("AI_MAX_JOBS_PER_ATTEMPT", "3"))
AI_MAX_JOBS_PER_USER_PER_DAY = limit_setting("AI_MAX_JOBS_PER_USER_PER_DAY")
AI_MAX_JOBS_PER_DAY = limit_setting("AI_MAX_JOBS_PER_DAY")
SIGNUP_ENABLED = os.getenv("SIGNUP_ENABLED", "false").lower() == "true"
if SIGNUP_ENABLED and (AI_MAX_JOBS_PER_USER_PER_DAY is None or AI_MAX_JOBS_PER_DAY is None):
    raise ImproperlyConfigured("Set AI_MAX_JOBS_PER_USER_PER_DAY and AI_MAX_JOBS_PER_DAY when SIGNUP_ENABLED is true.")
LOGIN_MAX_REQUESTS_PER_IP = limit_setting("LOGIN_MAX_REQUESTS_PER_IP", 30)
SIGNUP_MAX_REQUESTS_PER_IP = limit_setting("SIGNUP_MAX_REQUESTS_PER_IP", 30)
SIGNUP_MAX_SUCCESSES_PER_IP = limit_setting("SIGNUP_MAX_SUCCESSES_PER_IP", 20)
USERNAME_CHECK_MAX_REQUESTS_PER_IP = limit_setting("USERNAME_CHECK_MAX_REQUESTS_PER_IP", 60)
try:
    TRUSTED_PROXIES = tuple(
        ipaddress.ip_network(entry.strip())
        for entry in os.getenv("TRUSTED_PROXIES", "").split(",")
        if entry.strip()
    )
except ValueError as error:
    raise ImproperlyConfigured("TRUSTED_PROXIES must be a comma-separated list of CIDR networks.") from error
CLIENT_IP_HEADER = os.getenv("CLIENT_IP_HEADER", "").strip()
if bool(TRUSTED_PROXIES) != bool(CLIENT_IP_HEADER):
    raise ImproperlyConfigured("Set TRUSTED_PROXIES and CLIENT_IP_HEADER together.")
# Attempt logs carry only a keyed prefix of the client IP; see solfege.auth_views.
LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "handlers": {"console": {"class": "logging.StreamHandler"}},
    "loggers": {"solfege": {"handlers": ["console"], "level": "INFO", "propagate": False}},
}
POLICY_ROOT = BASE_DIR / 'policies'
