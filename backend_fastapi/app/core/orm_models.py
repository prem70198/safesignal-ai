from sqlalchemy import Boolean, Float, Integer, JSON, String, Text
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column


class Base(DeclarativeBase):
    pass


class UserORM(Base):
    __tablename__ = "users"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    phone: Mapped[str] = mapped_column(String(32), index=True)
    email: Mapped[str | None] = mapped_column(String(200), nullable=True, index=True)
    firebase_uid: Mapped[str | None] = mapped_column(String(128), nullable=True, index=True)
    name: Mapped[str] = mapped_column(String(120))
    language: Mapped[str] = mapped_column(String(16), default="en")
    pin_hash: Mapped[str] = mapped_column(Text)
    created_at: Mapped[str] = mapped_column(String(64))
    deleted_at: Mapped[str | None] = mapped_column(String(64), nullable=True)
    abuse_flagged: Mapped[bool] = mapped_column(Boolean, default=False)
    false_alarm_count: Mapped[int] = mapped_column(Integer, default=0)


class ConsentORM(Base):
    __tablename__ = "consents"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    user_id: Mapped[str] = mapped_column(String(64), index=True)
    type: Mapped[str] = mapped_column(String(64))
    version: Mapped[str] = mapped_column(String(64))
    granted: Mapped[bool] = mapped_column(Boolean)
    at: Mapped[str] = mapped_column(String(64))


class TrustedContactORM(Base):
    __tablename__ = "trusted_contacts"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    user_id: Mapped[str] = mapped_column(String(64), index=True)
    name: Mapped[str] = mapped_column(String(120))
    phone: Mapped[str] = mapped_column(String(32))
    relation: Mapped[str] = mapped_column(String(64))
    is_primary: Mapped[bool] = mapped_column(Boolean, default=False)
    is_campus_security: Mapped[bool] = mapped_column(Boolean, default=False)
    fcm_token: Mapped[str | None] = mapped_column(Text, nullable=True)


class DeviceORM(Base):
    __tablename__ = "devices"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    user_id: Mapped[str] = mapped_column(String(64), index=True)
    serial: Mapped[str] = mapped_column(String(120))
    secret_hash: Mapped[str] = mapped_column(String(128))
    fw_version: Mapped[str] = mapped_column(String(32))
    model_version: Mapped[str] = mapped_column(String(64))
    ble_address: Mapped[str | None] = mapped_column(String(64), nullable=True)
    service_uuid: Mapped[str | None] = mapped_column(String(64), nullable=True)
    bonded: Mapped[bool] = mapped_column(Boolean, default=True)
    battery: Mapped[int] = mapped_column(Integer, default=95)
    last_seen: Mapped[str] = mapped_column(String(64))
    registered_at: Mapped[str] = mapped_column(String(64))
    status: Mapped[str] = mapped_column(String(32), default="connected")
    health_flags: Mapped[dict | None] = mapped_column(JSON, nullable=True)


class SiteORM(Base):
    __tablename__ = "sites"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    name: Mapped[str] = mapped_column(String(200))
    polygon: Mapped[list] = mapped_column(JSON)
    security_phone: Mapped[str] = mapped_column(String(32))


class StaffORM(Base):
    __tablename__ = "staff"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    org_id: Mapped[str] = mapped_column(String(64))
    name: Mapped[str] = mapped_column(String(120))
    email: Mapped[str] = mapped_column(String(160), unique=True, index=True)
    role: Mapped[str] = mapped_column(String(32))
    assigned_sites: Mapped[list] = mapped_column(JSON)
    password_hash: Mapped[str] = mapped_column(Text)
    mfa_secret: Mapped[str] = mapped_column(String(64))
    mfa: Mapped[bool] = mapped_column(Boolean, default=True)


class IncidentORM(Base):
    __tablename__ = "incidents"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    user_id: Mapped[str] = mapped_column(String(64), index=True)
    wearer_name: Mapped[str] = mapped_column(String(120))
    wearer_phone: Mapped[str] = mapped_column(String(32))
    client_incident_id: Mapped[str] = mapped_column(String(128), index=True)
    trigger: Mapped[str] = mapped_column(String(64))
    confirmation: Mapped[str] = mapped_column(String(64))
    status: Mapped[str] = mapped_column(String(32), index=True)
    started_at: Mapped[str] = mapped_column(String(64), index=True)
    resolved_at: Mapped[str | None] = mapped_column(String(64), nullable=True)
    closed_at: Mapped[str | None] = mapped_column(String(64), nullable=True)
    closed_by: Mapped[str | None] = mapped_column(String(64), nullable=True)
    outcome: Mapped[str | None] = mapped_column(Text, nullable=True)
    site_id: Mapped[str | None] = mapped_column(String(64), nullable=True, index=True)
    maps_url: Mapped[str] = mapped_column(Text)
    tracking_token: Mapped[str | None] = mapped_column(String(128), nullable=True)
    latest_location: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    last_good_outdoor: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    campus_zone_label: Mapped[str | None] = mapped_column(String(120), nullable=True)
    is_indoor_low_accuracy: Mapped[bool] = mapped_column(Boolean, default=False)
    location_confidence: Mapped[str] = mapped_column(String(32), default="high")
    location_hint: Mapped[str | None] = mapped_column(Text, nullable=True)
    battery_level: Mapped[int | None] = mapped_column(Integer, nullable=True)
    guard_visible: Mapped[bool] = mapped_column(Boolean, default=True)
    ack_timeout_seconds: Mapped[int | None] = mapped_column(Integer, nullable=True)
    ack_deadline_at: Mapped[str | None] = mapped_column(String(64), nullable=True)
    escalated_at: Mapped[str | None] = mapped_column(String(64), nullable=True)
    fallback_112_triggered: Mapped[bool] = mapped_column(Boolean, default=False)
    abuse_flagged: Mapped[bool] = mapped_column(Boolean, default=False)


class IncidentEventORM(Base):
    __tablename__ = "incident_events"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    incident_id: Mapped[str] = mapped_column(String(64), index=True)
    type: Mapped[str] = mapped_column(String(64))
    actor: Mapped[str] = mapped_column(String(120))
    data: Mapped[dict] = mapped_column(JSON)
    at: Mapped[str] = mapped_column(String(64))


class LocationORM(Base):
    __tablename__ = "locations"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    incident_id: Mapped[str] = mapped_column(String(64), index=True)
    latitude: Mapped[float] = mapped_column(Float)
    longitude: Mapped[float] = mapped_column(Float)
    accuracy_m: Mapped[float] = mapped_column(Float)
    speed: Mapped[float | None] = mapped_column(Float, nullable=True)
    campus_zone_label: Mapped[str | None] = mapped_column(String(120), nullable=True)
    is_indoor_low_accuracy: Mapped[bool] = mapped_column(Boolean, default=False)
    location_confidence: Mapped[str | None] = mapped_column(String(32), nullable=True)
    location_hint: Mapped[str | None] = mapped_column(Text, nullable=True)
    at: Mapped[str] = mapped_column(String(64))


class DeliveryORM(Base):
    __tablename__ = "deliveries"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    incident_id: Mapped[str] = mapped_column(String(64), index=True)
    contact_id: Mapped[str] = mapped_column(String(64))
    contact_name: Mapped[str] = mapped_column(String(120))
    contact_phone: Mapped[str] = mapped_column(String(32))
    channel: Mapped[str] = mapped_column(String(32))  # sms | push | voice
    provider: Mapped[str | None] = mapped_column(String(64), nullable=True)
    status: Mapped[str] = mapped_column(String(32), index=True)
    attempts: Mapped[int] = mapped_column(Integer, default=0)
    last_error: Mapped[str | None] = mapped_column(Text, nullable=True)
    provider_message_id: Mapped[str | None] = mapped_column(String(128), nullable=True)
    message: Mapped[str] = mapped_column(Text)
    at: Mapped[str] = mapped_column(String(64))
    updated_at: Mapped[str | None] = mapped_column(String(64), nullable=True)


class AssignmentORM(Base):
    __tablename__ = "assignments"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    incident_id: Mapped[str] = mapped_column(String(64), index=True)
    assigned_by: Mapped[str] = mapped_column(String(64))
    assigned_to_id: Mapped[str] = mapped_column(String(64))
    assigned_to_name: Mapped[str] = mapped_column(String(120))
    at: Mapped[str] = mapped_column(String(64))


class AiPromptEventORM(Base):
    __tablename__ = "ai_prompt_events"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    user_id: Mapped[str] = mapped_column(String(64), index=True)
    device_id: Mapped[str | None] = mapped_column(String(64), nullable=True)
    model_version: Mapped[str] = mapped_column(String(64))
    trigger_signal: Mapped[str] = mapped_column(String(64))
    shown_at: Mapped[str] = mapped_column(String(64))
    reply: Mapped[str] = mapped_column(String(16))
    reply_ms: Mapped[int] = mapped_column(Integer)
    recorded_at: Mapped[str] = mapped_column(String(64))


class AiFeedbackORM(Base):
    __tablename__ = "ai_feedback"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    prompt_event_id: Mapped[str] = mapped_column(String(64), index=True)
    user_id: Mapped[str] = mapped_column(String(64), index=True)
    false_alarm: Mapped[bool] = mapped_column(Boolean)
    notes: Mapped[str | None] = mapped_column(Text, nullable=True)
    recorded_at: Mapped[str] = mapped_column(String(64))


class AiFeedbackClipORM(Base):
    __tablename__ = "ai_feedback_clips"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    feedback_id: Mapped[str] = mapped_column(String(64), index=True)
    user_id: Mapped[str] = mapped_column(String(64), index=True)
    duration_ms: Mapped[int] = mapped_column(Integer)
    sample_rate_hz: Mapped[int] = mapped_column(Integer)
    clip_sha256: Mapped[str] = mapped_column(String(128))
    encrypted_payload_b64: Mapped[str] = mapped_column(Text)
    created_at: Mapped[str] = mapped_column(String(64))
    expires_at: Mapped[str] = mapped_column(String(64))


class ModelVersionORM(Base):
    __tablename__ = "model_versions"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    kind: Mapped[str] = mapped_column(String(64))
    version: Mapped[str] = mapped_column(String(32))
    sha256: Mapped[str] = mapped_column(String(128))
    metrics: Mapped[dict] = mapped_column(JSON)
    status: Mapped[str] = mapped_column(String(32))
    signed_url: Mapped[str] = mapped_column(Text)


class PublicTokenORM(Base):
    __tablename__ = "public_tokens"

    token: Mapped[str] = mapped_column(String(128), primary_key=True)
    incident_id: Mapped[str] = mapped_column(String(64), index=True)
    user_id: Mapped[str] = mapped_column(String(64))
    created_at: Mapped[str] = mapped_column(String(64))
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)


class AuditLogORM(Base):
    __tablename__ = "audit_log"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    actor: Mapped[str] = mapped_column(String(120), index=True)
    action: Mapped[str] = mapped_column(String(120), index=True)
    record: Mapped[str] = mapped_column(String(120))
    details: Mapped[dict] = mapped_column(JSON)
    at: Mapped[str] = mapped_column(String(64))


class AbuseReviewORM(Base):
    __tablename__ = "abuse_reviews"

    id: Mapped[str] = mapped_column(String(64), primary_key=True)
    user_id: Mapped[str] = mapped_column(String(64), index=True)
    reason: Mapped[str] = mapped_column(String(160))
    false_alarm_count: Mapped[int] = mapped_column(Integer)
    status: Mapped[str] = mapped_column(String(32), default="pending_review")
    created_at: Mapped[str] = mapped_column(String(64))
