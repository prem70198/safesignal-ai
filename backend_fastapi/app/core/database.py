import os
import threading
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from argon2 import PasswordHasher
import pyotp
from sqlalchemy import create_engine, delete, inspect, select, text
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

from .config import settings
from .orm_models import (
    AbuseReviewORM,
    AiFeedbackClipORM,
    AiFeedbackORM,
    AiPromptEventORM,
    AssignmentORM,
    AuditLogORM,
    Base,
    ConsentORM,
    DeliveryORM,
    DeviceORM,
    IncidentEventORM,
    IncidentORM,
    LocationORM,
    ModelVersionORM,
    PublicTokenORM,
    SiteORM,
    StaffORM,
    TrustedContactORM,
    UserORM,
)

_argon2_hasher = PasswordHasher()


def _to_sync_url(url: str) -> str:
    if url.startswith("sqlite+aiosqlite://"):
        return url.replace("sqlite+aiosqlite://", "sqlite://", 1)
    if url.startswith("postgresql+asyncpg://"):
        return url.replace("postgresql+asyncpg://", "postgresql://", 1)
    return url


def _to_async_url(url: str) -> str:
    if url.startswith("sqlite:///") or url == "sqlite:///:memory:":
        return url.replace("sqlite://", "sqlite+aiosqlite://", 1)
    if url.startswith("postgresql://"):
        return url.replace("postgresql://", "postgresql+asyncpg://", 1)
    return url


def _orm_to_dict(row: Any, columns: List[str]) -> Dict[str, Any]:
    return {col: getattr(row, col) for col in columns}


class DatabaseStore:
    """
    SQLAlchemy-backed persistent repository store (F-13) with PostgreSQL+PostGIS
    migration compatibility and SQLite local persistence across restarts.
    """

    def __init__(self, database_url: Optional[str] = None):
        self._lock = threading.RLock()
        self.database_url = database_url or settings.DATABASE_URL
        self._sync_url = _to_sync_url(self.database_url)

        connect_args = {"check_same_thread": False} if self._sync_url.startswith("sqlite") else {}
        if ":memory:" in self._sync_url:
            self.engine = create_engine(
                self._sync_url,
                future=True,
                connect_args=connect_args,
                poolclass=StaticPool,
            )
        else:
            self.engine = create_engine(self._sync_url, future=True, connect_args=connect_args)
        self.SessionLocal = sessionmaker(bind=self.engine, autoflush=False, autocommit=False, expire_on_commit=False)

        # Async engine & session factory for async endpoints & FastAPI readiness
        self.async_engine: AsyncEngine = create_async_engine(_to_async_url(self.database_url), future=True)
        self.AsyncSessionLocal = async_sessionmaker(self.async_engine, class_=AsyncSession, expire_on_commit=False)

        # Domain caches hydrated from persistent SQL tables
        self.users: Dict[str, dict] = {}
        self.consents: List[dict] = []
        self.contacts: Dict[str, dict] = {}
        self.devices: Dict[str, dict] = {}
        self.incidents: Dict[str, dict] = {}
        self.incident_events: List[dict] = []
        self.locations: List[dict] = []
        self.deliveries: List[dict] = []
        self.sites: Dict[str, dict] = {}
        self.staff: Dict[str, dict] = {}
        self.assignments: List[dict] = []
        self.ai_prompt_events: Dict[str, dict] = {}
        self.ai_feedback: List[dict] = []
        self.ai_feedback_clips: Dict[str, dict] = {}
        self.model_versions: Dict[str, dict] = {}
        self.audit_log: List[dict] = []
        self.abuse_reviews: List[dict] = []

        # Volatile caches (backed by RedisStore in F-14 when enabled)
        self.otp_cache: Dict[str, dict] = {}
        self.public_tokens: Dict[str, dict] = {}
        self.latest_locations: Dict[str, dict] = {}

        Base.metadata.create_all(self.engine)
        self._ensure_schema_columns()
        self.load_from_db()
        if not self.sites:
            self._seed_default_data()
            self.persist_all()

    def _seed_default_data(self) -> None:
        site_pune = "site_campus_pune"
        site_north = "site_hostel_north"
        self.sites[site_pune] = {
            "id": site_pune,
            "name": "Savithribai Phule University - Main Campus",
            "polygon": [
                [18.5520, 73.8240],
                [18.5540, 73.8290],
                [18.5500, 73.8320],
                [18.5480, 73.8250],
            ],
            "security_phone": "020-25601000",
        }
        self.sites[site_north] = {
            "id": site_north,
            "name": "North Campus Hostel Annex",
            "polygon": [
                [18.5600, 73.8240],
                [18.5620, 73.8290],
                [18.5580, 73.8310],
                [18.5570, 73.8250],
            ],
            "security_phone": "020-25601099",
        }

        if settings.APP_ENV != "production":
            demo_pw = os.getenv("STAFF_DEMO_PASSWORD", "SafeSignal@Campus#2026")
            demo_hash = _argon2_hasher.hash(demo_pw)
            demo_mfa_secret = os.getenv("STAFF_DEMO_MFA_SECRET", "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP")
            self.staff["staff_guard_01"] = {
                "id": "staff_guard_01",
                "org_id": "org_campus_security",
                "name": "Ramesh Patil (Guard Desk Gate 2)",
                "email": "security@campus.edu.in",
                "role": "guard",
                "assigned_sites": [site_pune],
                "password_hash": demo_hash,
                "mfa_secret": demo_mfa_secret,
                "mfa": True,
            }
            self.staff["staff_guard_north"] = {
                "id": "staff_guard_north",
                "org_id": "org_campus_security",
                "name": "Suresh Kale (North Hostel Desk)",
                "email": "north-guard@campus.edu.in",
                "role": "guard",
                "assigned_sites": [site_north],
                "password_hash": demo_hash,
                "mfa_secret": "KRSXG5CTMVRXEZLUKRSXG5CTMVRXEZLU",
                "mfa": True,
            }
            self.staff["staff_supervisor_01"] = {
                "id": "staff_supervisor_01",
                "org_id": "org_campus_security",
                "name": "Chief Security Supervisor",
                "email": "supervisor@campus.edu.in",
                "role": "supervisor",
                "assigned_sites": [site_pune, site_north],
                "password_hash": demo_hash,
                "mfa_secret": "MFRGGZDFMZTWQ2LKMFRGGZDFMZTWQ2LK",
                "mfa": True,
            }

        self.model_versions["v2.1.0-tflite"] = {
            "id": "v2.1.0-tflite",
            "kind": "distress_acoustic_motion",
            "version": "2.1.0",
            "sha256": "4a72d7350cb4a2b9062eb1473b64bc9f1a073f4e1586a14e9f73315a6b093392",
            "metrics": {"recall": 0.94, "precision": 0.91, "latency_ms": 42},
            "status": "live",
            "signed_url": "https://models.safesignal.campus/distress_v2.1.0.tflite",
        }

    def _ensure_schema_columns(self) -> None:
        inspector = inspect(self.engine)
        if "users" not in inspector.get_table_names():
            return
        existing = {col["name"] for col in inspector.get_columns("users")}
        with self.engine.begin() as conn:
            if "email" not in existing:
                conn.execute(text("ALTER TABLE users ADD COLUMN email VARCHAR(200)"))
            if "firebase_uid" not in existing:
                conn.execute(text("ALTER TABLE users ADD COLUMN firebase_uid VARCHAR(128)"))

    def load_from_db(self) -> None:
        with self._lock, self.SessionLocal() as session:
            self.users = {
                r.id: _orm_to_dict(
                    r,
                    ["id", "phone", "email", "firebase_uid", "name", "language", "pin_hash", "created_at", "deleted_at", "abuse_flagged", "false_alarm_count"],
                )
                for r in session.scalars(select(UserORM)).all()
            }
            self.consents = [
                _orm_to_dict(r, ["id", "user_id", "type", "version", "granted", "at"])
                for r in session.scalars(select(ConsentORM)).all()
            ]
            self.contacts = {
                r.id: _orm_to_dict(r, ["id", "user_id", "name", "phone", "relation", "is_primary", "is_campus_security", "fcm_token"])
                for r in session.scalars(select(TrustedContactORM)).all()
            }
            self.devices = {
                r.id: _orm_to_dict(
                    r,
                    [
                        "id", "user_id", "serial", "secret_hash", "fw_version", "model_version",
                        "ble_address", "service_uuid", "bonded", "battery", "last_seen",
                        "registered_at", "status", "health_flags",
                    ],
                )
                for r in session.scalars(select(DeviceORM)).all()
            }
            self.sites = {
                r.id: _orm_to_dict(r, ["id", "name", "polygon", "security_phone"])
                for r in session.scalars(select(SiteORM)).all()
            }
            self.staff = {
                r.id: _orm_to_dict(r, ["id", "org_id", "name", "email", "role", "assigned_sites", "password_hash", "mfa_secret", "mfa"])
                for r in session.scalars(select(StaffORM)).all()
            }
            self.incidents = {
                r.id: _orm_to_dict(
                    r,
                    [
                        "id", "user_id", "wearer_name", "wearer_phone", "client_incident_id", "trigger",
                        "confirmation", "status", "started_at", "resolved_at", "closed_at", "closed_by",
                        "outcome", "site_id", "maps_url", "tracking_token", "latest_location",
                        "last_good_outdoor", "campus_zone_label", "is_indoor_low_accuracy",
                        "location_confidence", "location_hint", "battery_level", "guard_visible",
                        "ack_timeout_seconds", "ack_deadline_at", "escalated_at",
                        "fallback_112_triggered", "abuse_flagged",
                    ],
                )
                for r in session.scalars(select(IncidentORM)).all()
            }
            self.incident_events = [
                _orm_to_dict(r, ["id", "incident_id", "type", "actor", "data", "at"])
                for r in session.scalars(select(IncidentEventORM)).all()
            ]
            self.locations = [
                _orm_to_dict(
                    r,
                    [
                        "incident_id", "latitude", "longitude", "accuracy_m", "speed",
                        "campus_zone_label", "is_indoor_low_accuracy", "location_confidence",
                        "location_hint", "at",
                    ],
                )
                for r in session.scalars(select(LocationORM)).all()
            ]
            for loc in self.locations:
                self.latest_locations[loc["incident_id"]] = loc

            self.deliveries = [
                _orm_to_dict(
                    r,
                    [
                        "id", "incident_id", "contact_id", "contact_name", "contact_phone",
                        "channel", "provider", "status", "attempts", "last_error",
                        "provider_message_id", "message", "at", "updated_at",
                    ],
                )
                for r in session.scalars(select(DeliveryORM)).all()
            ]
            self.assignments = [
                _orm_to_dict(r, ["id", "incident_id", "assigned_by", "assigned_to_id", "assigned_to_name", "at"])
                for r in session.scalars(select(AssignmentORM)).all()
            ]
            self.ai_prompt_events = {
                r.id: _orm_to_dict(
                    r,
                    ["id", "user_id", "device_id", "model_version", "trigger_signal", "shown_at", "reply", "reply_ms", "recorded_at"],
                )
                for r in session.scalars(select(AiPromptEventORM)).all()
            }
            self.ai_feedback = [
                _orm_to_dict(r, ["id", "prompt_event_id", "user_id", "false_alarm", "notes", "recorded_at"])
                for r in session.scalars(select(AiFeedbackORM)).all()
            ]
            self.ai_feedback_clips = {
                r.id: _orm_to_dict(
                    r,
                    ["id", "feedback_id", "user_id", "duration_ms", "sample_rate_hz", "clip_sha256", "encrypted_payload_b64", "created_at", "expires_at"],
                )
                for r in session.scalars(select(AiFeedbackClipORM)).all()
            }
            self.model_versions = {
                r.id: _orm_to_dict(r, ["id", "kind", "version", "sha256", "metrics", "status", "signed_url"])
                for r in session.scalars(select(ModelVersionORM)).all()
            }
            self.public_tokens = {
                r.token: _orm_to_dict(r, ["token", "incident_id", "user_id", "created_at", "is_active"])
                for r in session.scalars(select(PublicTokenORM)).all()
            }
            self.audit_log = [
                _orm_to_dict(r, ["id", "actor", "action", "record", "details", "at"])
                for r in session.scalars(select(AuditLogORM)).all()
            ]
            self.abuse_reviews = [
                _orm_to_dict(r, ["id", "user_id", "reason", "false_alarm_count", "status", "created_at"])
                for r in session.scalars(select(AbuseReviewORM)).all()
            ]

    def persist_all(self) -> None:
        with self._lock, self.SessionLocal() as session:
            for model_cls in [
                AbuseReviewORM, AuditLogORM, PublicTokenORM, ModelVersionORM,
                AiFeedbackClipORM, AiFeedbackORM, AiPromptEventORM, AssignmentORM,
                DeliveryORM, LocationORM, IncidentEventORM, IncidentORM,
                StaffORM, SiteORM, DeviceORM, TrustedContactORM, ConsentORM, UserORM,
            ]:
                session.execute(delete(model_cls))

            for u in self.users.values():
                session.add(UserORM(
                    id=u["id"], phone=u["phone"], email=u.get("email"), firebase_uid=u.get("firebase_uid"),
                    name=u["name"], language=u.get("language", "en"),
                    pin_hash=u["pin_hash"], created_at=u["created_at"], deleted_at=u.get("deleted_at"),
                    abuse_flagged=bool(u.get("abuse_flagged", False)),
                    false_alarm_count=int(u.get("false_alarm_count", 0)),
                ))
            for c in self.consents:
                session.add(ConsentORM(**c))
            for ct in self.contacts.values():
                session.add(TrustedContactORM(
                    id=ct["id"], user_id=ct["user_id"], name=ct["name"], phone=ct["phone"],
                    relation=ct["relation"], is_primary=bool(ct.get("is_primary", False)),
                    is_campus_security=bool(ct.get("is_campus_security", False)),
                    fcm_token=ct.get("fcm_token"),
                ))
            for dv in self.devices.values():
                session.add(DeviceORM(
                    id=dv["id"], user_id=dv["user_id"], serial=dv["serial"], secret_hash=dv["secret_hash"],
                    fw_version=dv["fw_version"], model_version=dv["model_version"],
                    ble_address=dv.get("ble_address"), service_uuid=dv.get("service_uuid"),
                    bonded=bool(dv.get("bonded", True)), battery=int(dv.get("battery", 95)),
                    last_seen=dv["last_seen"], registered_at=dv["registered_at"],
                    status=dv.get("status", "connected"), health_flags=dv.get("health_flags"),
                ))
            for st in self.sites.values():
                session.add(SiteORM(**st))
            for sf in self.staff.values():
                session.add(StaffORM(
                    id=sf["id"], org_id=sf["org_id"], name=sf["name"], email=sf["email"],
                    role=sf["role"], assigned_sites=sf.get("assigned_sites", []),
                    password_hash=sf["password_hash"], mfa_secret=sf["mfa_secret"],
                    mfa=bool(sf.get("mfa", True)),
                ))
            for inc in self.incidents.values():
                session.add(IncidentORM(
                    id=inc["id"], user_id=inc["user_id"], wearer_name=inc.get("wearer_name", "Wearer"),
                    wearer_phone=inc.get("wearer_phone", ""),
                    client_incident_id=inc.get("client_incident_id", inc["id"]),
                    trigger=inc.get("trigger", "manual_sos"),
                    confirmation=inc.get("confirmation", "confirmed_by_user"),
                    status=inc.get("status", "open"),
                    started_at=inc.get("started_at", ""),
                    resolved_at=inc.get("resolved_at"),
                    closed_at=inc.get("closed_at"), closed_by=inc.get("closed_by"),
                    outcome=inc.get("outcome"), site_id=inc.get("site_id"),
                    maps_url=inc.get("maps_url", ""),
                    tracking_token=inc.get("tracking_token"), latest_location=inc.get("latest_location"),
                    last_good_outdoor=inc.get("last_good_outdoor"),
                    campus_zone_label=inc.get("campus_zone_label"),
                    is_indoor_low_accuracy=bool(inc.get("is_indoor_low_accuracy", False)),
                    location_confidence=inc.get("location_confidence", "high"),
                    location_hint=inc.get("location_hint"), battery_level=inc.get("battery_level"),
                    guard_visible=bool(inc.get("guard_visible", True)),
                    ack_timeout_seconds=inc.get("ack_timeout_seconds"),
                    ack_deadline_at=inc.get("ack_deadline_at"), escalated_at=inc.get("escalated_at"),
                    fallback_112_triggered=bool(inc.get("fallback_112_triggered", False)),
                    abuse_flagged=bool(inc.get("abuse_flagged", False)),
                ))
            for ev in self.incident_events:
                session.add(IncidentEventORM(**ev))
            for loc in self.locations:
                session.add(LocationORM(
                    incident_id=loc["incident_id"], latitude=loc["latitude"], longitude=loc["longitude"],
                    accuracy_m=loc["accuracy_m"], speed=loc.get("speed"),
                    campus_zone_label=loc.get("campus_zone_label"),
                    is_indoor_low_accuracy=bool(loc.get("is_indoor_low_accuracy", False)),
                    location_confidence=loc.get("location_confidence"),
                    location_hint=loc.get("location_hint"), at=loc["at"],
                ))
            for dl in self.deliveries:
                session.add(DeliveryORM(
                    id=dl["id"], incident_id=dl["incident_id"], contact_id=dl["contact_id"],
                    contact_name=dl["contact_name"], contact_phone=dl["contact_phone"],
                    channel=dl["channel"], provider=dl.get("provider"), status=dl["status"],
                    attempts=int(dl.get("attempts", 0)), last_error=dl.get("last_error"),
                    provider_message_id=dl.get("provider_message_id"), message=dl["message"],
                    at=dl["at"], updated_at=dl.get("updated_at"),
                ))
            for asg in self.assignments:
                session.add(AssignmentORM(**asg))
            for pe in self.ai_prompt_events.values():
                session.add(AiPromptEventORM(**pe))
            for fb in self.ai_feedback:
                session.add(AiFeedbackORM(**fb))
            for cl in self.ai_feedback_clips.values():
                session.add(AiFeedbackClipORM(
                    id=cl["id"],
                    feedback_id=cl["feedback_id"],
                    user_id=cl["user_id"],
                    duration_ms=int(cl["duration_ms"]),
                    sample_rate_hz=int(cl["sample_rate_hz"]),
                    clip_sha256=cl["clip_sha256"],
                    encrypted_payload_b64=cl.get("encrypted_payload_b64") or cl.get("storage_encryption", "AES-256-GCM"),
                    created_at=cl["created_at"],
                    expires_at=cl.get("expires_at") or cl.get("retention_expires_at", ""),
                ))
            for mv in self.model_versions.values():
                session.add(ModelVersionORM(**mv))
            for tk, tval in self.public_tokens.items():
                session.add(PublicTokenORM(
                    token=tk, incident_id=tval["incident_id"], user_id=tval["user_id"],
                    created_at=tval["created_at"], is_active=bool(tval.get("is_active", True)),
                ))
            for aud in self.audit_log:
                session.add(AuditLogORM(**aud))
            for rev in self.abuse_reviews:
                session.add(AbuseReviewORM(**rev))

            session.commit()

    def record_audit(self, actor: str, action: str, record: str, details: Optional[Dict[str, Any]] = None) -> None:
        with self._lock:
            self.audit_log.append({
                "id": f"aud_{uuid.uuid4().hex[:10]}",
                "actor": actor,
                "action": action,
                "record": record,
                "details": details or {},
                "at": datetime.now(timezone.utc).isoformat(),
            })
            self.persist_all()

    def close(self) -> None:
        self.engine.dispose()


db = DatabaseStore()
