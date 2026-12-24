import os
import secrets
import sys
from typing import List
from pydantic import BaseModel, Field


def _default_app_env() -> str:
    return os.getenv("APP_ENV", "development").strip().lower()


def _load_active_jwt_secret() -> str:
    # F-16: Never embed a hardcoded static secret string in source code.
    env_secret = os.getenv("JWT_SECRET", "").strip()
    if env_secret:
        return env_secret
    return secrets.token_urlsafe(32)


def _load_previous_jwt_secrets() -> List[str]:
    raw = os.getenv("JWT_PREVIOUS_SECRETS", "").strip()
    if not raw:
        return []
    return [item.strip() for item in raw.split(",") if item.strip()]


def _default_database_url() -> str:
    env_url = os.getenv("DATABASE_URL", "").strip()
    if env_url:
        return env_url
    if "unittest" in sys.modules or "pytest" in sys.modules:
        return "sqlite+aiosqlite:///:memory:"
    return "sqlite+aiosqlite:///./safesignal_gateway.db"


class Settings(BaseModel):
    APP_NAME: str = "SafeSignal Emergency Gateway"
    VERSION: str = "2.1.0"
    API_V1_PREFIX: str = "/v1"
    APP_ENV: str = Field(default_factory=_default_app_env)

    # Security & JWT Key Rotation (F-16)
    JWT_SECRET: str = Field(default_factory=_load_active_jwt_secret)
    JWT_PREVIOUS_SECRETS: List[str] = Field(default_factory=_load_previous_jwt_secrets)
    JWT_KEY_ID: str = Field(default_factory=lambda: os.getenv("JWT_KEY_ID", "k_active"))
    JWT_ALGORITHM: str = "HS256"
    ACCESS_TOKEN_EXPIRE_MINUTES: int = 15
    REFRESH_TOKEN_EXPIRE_DAYS: int = 30
    FORCE_TLS: bool = Field(
        default_factory=lambda: os.getenv(
            "FORCE_TLS", "true" if _default_app_env() == "production" else "false"
        ).lower() == "true"
    )

    # Dev OTP Flag (strictly forbidden in production by validate_runtime_security)
    ALLOW_DEV_OTP: bool = Field(
        default_factory=lambda: os.getenv("ALLOW_DEV_OTP", "false").lower() == "true"
    )
    DEV_OTP_CODE: str = Field(default_factory=lambda: os.getenv("DEV_OTP_CODE", ""))

    # Persistence & Multi-Worker Backends (F-13, F-14)
    DATABASE_URL: str = Field(default_factory=_default_database_url)
    REDIS_URL: str = Field(default_factory=lambda: os.getenv("REDIS_URL", ""))
    WORKER_ID: str = Field(default_factory=lambda: os.getenv("WORKER_ID", f"wrk_{secrets.token_hex(4)}"))

    # Campus Emergency Contact Info
    CAMPUS_SECURITY_PHONE: str = "020-25601000"
    NATIONAL_EMERGENCY_PHONE: str = "112"

    # Pins
    DEFAULT_SAFETY_PIN: str = "1234"
    COVERT_DURESS_PIN: str = "9876"

    # Escalation & Abuse / OTP Limits (N-06, N-10)
    ESCALATION_TIMER_SECONDS: int = 120
    OTP_EXPIRY_SECONDS: int = 300
    OTP_MAX_ATTEMPTS: int = 3
    OTP_LOCKOUT_SECONDS: int = 900
    OTP_RATE_LIMIT_MAX_REQUESTS: int = 5
    OTP_RATE_WINDOW_SECONDS: int = 900
    MAX_INCIDENTS_PER_HOUR: int = 5
    FALSE_ALARM_FLAG_THRESHOLD: int = 3

    # External Dispatch Providers (F-15)
    SMS_PROVIDER_URL: str = Field(default_factory=lambda: os.getenv("SMS_PROVIDER_URL", ""))
    SMS_AUTH_KEY: str = Field(default_factory=lambda: os.getenv("SMS_AUTH_KEY", ""))
    SMS_SENDER_ID: str = Field(default_factory=lambda: os.getenv("SMS_SENDER_ID", "SAFSIG"))
    SMS_DLT_TEMPLATE_ID: str = Field(default_factory=lambda: os.getenv("SMS_DLT_TEMPLATE_ID", ""))
    FCM_PROJECT_ID: str = Field(default_factory=lambda: os.getenv("FCM_PROJECT_ID", ""))
    FIREBASE_PROJECT_ID: str = Field(default_factory=lambda: os.getenv("FIREBASE_PROJECT_ID", "safesignal-5f613"))
    FCM_SERVER_TOKEN: str = Field(default_factory=lambda: os.getenv("FCM_SERVER_TOKEN", ""))
    VOICE_PROVIDER_URL: str = Field(default_factory=lambda: os.getenv("VOICE_PROVIDER_URL", ""))
    VOICE_AUTH_TOKEN: str = Field(default_factory=lambda: os.getenv("VOICE_AUTH_TOKEN", ""))
    DISPATCH_MAX_RETRIES: int = 3


def validate_runtime_security(cfg: "Settings") -> None:
    """
    F-16 Startup Gate: fails fast if production is booted with dev OTP bypasses,
    missing/weak JWT secret, or missing environment credentials.
    """
    if cfg.APP_ENV == "production":
        if cfg.ALLOW_DEV_OTP or bool(cfg.DEV_OTP_CODE.strip()):
            raise RuntimeError(
                "F-16 Security Violation: ALLOW_DEV_OTP / DEV_OTP_CODE cannot be set when APP_ENV=production."
            )
        raw_env_jwt = os.getenv("JWT_SECRET", "").strip()
        if len(raw_env_jwt) < 32:
            raise RuntimeError(
                "F-16 Security Violation: JWT_SECRET environment variable (>= 32 chars) is mandatory in production."
            )
        if cfg.DATABASE_URL.startswith("sqlite"):
            raise RuntimeError(
                "F-13 Configuration Violation: SQLite is restricted to dev/test; use PostgreSQL+PostGIS in production."
            )


settings = Settings()
