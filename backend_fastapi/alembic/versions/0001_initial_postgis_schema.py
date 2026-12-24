"""Initial SafeSignal Phase 3 PostgreSQL+PostGIS schema

Revision ID: 0001_initial_postgis
Revises:
Create Date: 2026-12-10
"""
from alembic import op
import sqlalchemy as sa

revision = "0001_initial_postgis"
down_revision = None
branch_labels = None
depends_on = None


def upgrade() -> None:
    bind = op.get_bind()
    is_postgres = bind.dialect.name == "postgresql"
    if is_postgres:
        op.execute("CREATE EXTENSION IF NOT EXISTS postgis")

    op.create_table(
        "users",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("phone", sa.String(32), nullable=False, index=True),
        sa.Column("name", sa.String(120), nullable=False),
        sa.Column("language", sa.String(16), nullable=False, server_default="en"),
        sa.Column("pin_hash", sa.Text(), nullable=False),
        sa.Column("created_at", sa.String(64), nullable=False),
        sa.Column("deleted_at", sa.String(64), nullable=True),
        sa.Column("abuse_flagged", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("false_alarm_count", sa.Integer(), nullable=False, server_default="0"),
    )
    op.create_table(
        "consents",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("user_id", sa.String(64), nullable=False, index=True),
        sa.Column("type", sa.String(64), nullable=False),
        sa.Column("version", sa.String(64), nullable=False),
        sa.Column("granted", sa.Boolean(), nullable=False),
        sa.Column("at", sa.String(64), nullable=False),
    )
    op.create_table(
        "trusted_contacts",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("user_id", sa.String(64), nullable=False, index=True),
        sa.Column("name", sa.String(120), nullable=False),
        sa.Column("phone", sa.String(32), nullable=False),
        sa.Column("relation", sa.String(64), nullable=False),
        sa.Column("is_primary", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("is_campus_security", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("fcm_token", sa.Text(), nullable=True),
    )
    op.create_table(
        "devices",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("user_id", sa.String(64), nullable=False, index=True),
        sa.Column("serial", sa.String(120), nullable=False),
        sa.Column("secret_hash", sa.String(128), nullable=False),
        sa.Column("fw_version", sa.String(32), nullable=False),
        sa.Column("model_version", sa.String(64), nullable=False),
        sa.Column("ble_address", sa.String(64), nullable=True),
        sa.Column("service_uuid", sa.String(64), nullable=True),
        sa.Column("bonded", sa.Boolean(), nullable=False, server_default=sa.true()),
        sa.Column("battery", sa.Integer(), nullable=False, server_default="95"),
        sa.Column("last_seen", sa.String(64), nullable=False),
        sa.Column("registered_at", sa.String(64), nullable=False),
        sa.Column("status", sa.String(32), nullable=False, server_default="connected"),
        sa.Column("health_flags", sa.JSON(), nullable=True),
    )
    op.create_table(
        "sites",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("name", sa.String(200), nullable=False),
        sa.Column("polygon", sa.JSON(), nullable=False),
        sa.Column("security_phone", sa.String(32), nullable=False),
    )
    op.create_table(
        "staff",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("org_id", sa.String(64), nullable=False),
        sa.Column("name", sa.String(120), nullable=False),
        sa.Column("email", sa.String(160), nullable=False, unique=True),
        sa.Column("role", sa.String(32), nullable=False),
        sa.Column("assigned_sites", sa.JSON(), nullable=False),
        sa.Column("password_hash", sa.Text(), nullable=False),
        sa.Column("mfa_secret", sa.String(64), nullable=False),
        sa.Column("mfa", sa.Boolean(), nullable=False, server_default=sa.true()),
    )
    op.create_table(
        "incidents",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("user_id", sa.String(64), nullable=False, index=True),
        sa.Column("wearer_name", sa.String(120), nullable=False),
        sa.Column("wearer_phone", sa.String(32), nullable=False),
        sa.Column("client_incident_id", sa.String(128), nullable=False, index=True),
        sa.Column("trigger", sa.String(64), nullable=False),
        sa.Column("confirmation", sa.String(64), nullable=False),
        sa.Column("status", sa.String(32), nullable=False, index=True),
        sa.Column("started_at", sa.String(64), nullable=False, index=True),
        sa.Column("resolved_at", sa.String(64), nullable=True),
        sa.Column("closed_at", sa.String(64), nullable=True),
        sa.Column("closed_by", sa.String(64), nullable=True),
        sa.Column("outcome", sa.Text(), nullable=True),
        sa.Column("site_id", sa.String(64), nullable=True, index=True),
        sa.Column("maps_url", sa.Text(), nullable=False),
        sa.Column("tracking_token", sa.String(128), nullable=True),
        sa.Column("latest_location", sa.JSON(), nullable=True),
        sa.Column("last_good_outdoor", sa.JSON(), nullable=True),
        sa.Column("campus_zone_label", sa.String(120), nullable=True),
        sa.Column("is_indoor_low_accuracy", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("location_confidence", sa.String(32), nullable=False, server_default="high"),
        sa.Column("location_hint", sa.Text(), nullable=True),
        sa.Column("battery_level", sa.Integer(), nullable=True),
        sa.Column("guard_visible", sa.Boolean(), nullable=False, server_default=sa.true()),
        sa.Column("ack_timeout_seconds", sa.Integer(), nullable=True),
        sa.Column("ack_deadline_at", sa.String(64), nullable=True),
        sa.Column("escalated_at", sa.String(64), nullable=True),
        sa.Column("fallback_112_triggered", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("abuse_flagged", sa.Boolean(), nullable=False, server_default=sa.false()),
    )
    op.create_table(
        "incident_events",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("incident_id", sa.String(64), nullable=False, index=True),
        sa.Column("type", sa.String(64), nullable=False),
        sa.Column("actor", sa.String(120), nullable=False),
        sa.Column("data", sa.JSON(), nullable=False),
        sa.Column("at", sa.String(64), nullable=False),
    )
    op.create_table(
        "locations",
        sa.Column("id", sa.Integer(), primary_key=True, autoincrement=True),
        sa.Column("incident_id", sa.String(64), nullable=False, index=True),
        sa.Column("latitude", sa.Float(), nullable=False),
        sa.Column("longitude", sa.Float(), nullable=False),
        sa.Column("accuracy_m", sa.Float(), nullable=False),
        sa.Column("speed", sa.Float(), nullable=True),
        sa.Column("campus_zone_label", sa.String(120), nullable=True),
        sa.Column("is_indoor_low_accuracy", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("location_confidence", sa.String(32), nullable=True),
        sa.Column("location_hint", sa.Text(), nullable=True),
        sa.Column("at", sa.String(64), nullable=False),
    )
    op.create_table(
        "deliveries",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("incident_id", sa.String(64), nullable=False, index=True),
        sa.Column("contact_id", sa.String(64), nullable=False),
        sa.Column("contact_name", sa.String(120), nullable=False),
        sa.Column("contact_phone", sa.String(32), nullable=False),
        sa.Column("channel", sa.String(32), nullable=False),
        sa.Column("provider", sa.String(64), nullable=True),
        sa.Column("status", sa.String(32), nullable=False, index=True),
        sa.Column("attempts", sa.Integer(), nullable=False, server_default="0"),
        sa.Column("last_error", sa.Text(), nullable=True),
        sa.Column("provider_message_id", sa.String(128), nullable=True),
        sa.Column("message", sa.Text(), nullable=False),
        sa.Column("at", sa.String(64), nullable=False),
        sa.Column("updated_at", sa.String(64), nullable=True),
    )
    op.create_table(
        "assignments",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("incident_id", sa.String(64), nullable=False, index=True),
        sa.Column("assigned_by", sa.String(64), nullable=False),
        sa.Column("assigned_to_id", sa.String(64), nullable=False),
        sa.Column("assigned_to_name", sa.String(120), nullable=False),
        sa.Column("at", sa.String(64), nullable=False),
    )
    op.create_table(
        "ai_prompt_events",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("user_id", sa.String(64), nullable=False, index=True),
        sa.Column("device_id", sa.String(64), nullable=True),
        sa.Column("model_version", sa.String(64), nullable=False),
        sa.Column("trigger_signal", sa.String(64), nullable=False),
        sa.Column("shown_at", sa.String(64), nullable=False),
        sa.Column("reply", sa.String(16), nullable=False),
        sa.Column("reply_ms", sa.Integer(), nullable=False),
        sa.Column("recorded_at", sa.String(64), nullable=False),
    )
    op.create_table(
        "ai_feedback",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("prompt_event_id", sa.String(64), nullable=False, index=True),
        sa.Column("user_id", sa.String(64), nullable=False, index=True),
        sa.Column("false_alarm", sa.Boolean(), nullable=False),
        sa.Column("notes", sa.Text(), nullable=True),
        sa.Column("recorded_at", sa.String(64), nullable=False),
    )
    op.create_table(
        "ai_feedback_clips",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("feedback_id", sa.String(64), nullable=False, index=True),
        sa.Column("user_id", sa.String(64), nullable=False, index=True),
        sa.Column("duration_ms", sa.Integer(), nullable=False),
        sa.Column("sample_rate_hz", sa.Integer(), nullable=False),
        sa.Column("clip_sha256", sa.String(128), nullable=False),
        sa.Column("encrypted_payload_b64", sa.Text(), nullable=False),
        sa.Column("created_at", sa.String(64), nullable=False),
        sa.Column("expires_at", sa.String(64), nullable=False),
    )
    op.create_table(
        "model_versions",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("kind", sa.String(64), nullable=False),
        sa.Column("version", sa.String(32), nullable=False),
        sa.Column("sha256", sa.String(128), nullable=False),
        sa.Column("metrics", sa.JSON(), nullable=False),
        sa.Column("status", sa.String(32), nullable=False),
        sa.Column("signed_url", sa.Text(), nullable=False),
    )
    op.create_table(
        "public_tokens",
        sa.Column("token", sa.String(128), primary_key=True),
        sa.Column("incident_id", sa.String(64), nullable=False, index=True),
        sa.Column("user_id", sa.String(64), nullable=False),
        sa.Column("created_at", sa.String(64), nullable=False),
        sa.Column("is_active", sa.Boolean(), nullable=False, server_default=sa.true()),
    )
    op.create_table(
        "audit_log",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("actor", sa.String(120), nullable=False, index=True),
        sa.Column("action", sa.String(120), nullable=False, index=True),
        sa.Column("record", sa.String(120), nullable=False),
        sa.Column("details", sa.JSON(), nullable=False),
        sa.Column("at", sa.String(64), nullable=False),
    )
    op.create_table(
        "abuse_reviews",
        sa.Column("id", sa.String(64), primary_key=True),
        sa.Column("user_id", sa.String(64), nullable=False, index=True),
        sa.Column("reason", sa.String(160), nullable=False),
        sa.Column("false_alarm_count", sa.Integer(), nullable=False),
        sa.Column("status", sa.String(32), nullable=False, server_default="pending_review"),
        sa.Column("created_at", sa.String(64), nullable=False),
    )

    if is_postgres:
        op.execute("ALTER TABLE locations ADD COLUMN geom geometry(Point, 4326)")
        op.execute("CREATE INDEX idx_locations_geom ON locations USING GIST (geom)")


def downgrade() -> None:
    for tbl in [
        "abuse_reviews",
        "audit_log",
        "public_tokens",
        "model_versions",
        "ai_feedback_clips",
        "ai_feedback",
        "ai_prompt_events",
        "assignments",
        "deliveries",
        "locations",
        "incident_events",
        "incidents",
        "staff",
        "sites",
        "devices",
        "trusted_contacts",
        "consents",
        "users",
    ]:
        op.drop_table(tbl)
