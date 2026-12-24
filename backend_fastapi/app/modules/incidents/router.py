import secrets
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional
from fastapi import APIRouter, Depends, Header, status

from ...core.config import settings
from ...core.database import db
from ...core.events import event_bus
from ...core.exceptions import ProblemException
from ...core.redis_store import redis_store
from ...core.security import get_current_user, is_duress_pin, verify_pin
from ..dispatch.service import dispatcher
from .location_zones import evaluate_location_fix
from .schemas import (
    IncidentCancelRequest,
    IncidentCreate,
    IncidentResolveRequest,
    IncidentResponse,
    LocationBatch,
)
from .state_machine import IncidentStatus, transition_incident

router = APIRouter(prefix="/incidents", tags=["Incidents"])

@router.post("", response_model=IncidentResponse, status_code=status.HTTP_201_CREATED)
async def create_incident(
    payload: IncidentCreate,
    idempotency_key: Optional[str] = Header(None, alias="Idempotency-Key"),
    current_user: Dict[str, Any] = Depends(get_current_user),
):
    user_id = current_user["sub"]
    
    # 1. Idempotency Check: if client_incident_id or Idempotency-Key already exists, return existing
    raw_idem = idempotency_key if isinstance(idempotency_key, str) and idempotency_key.strip() else None
    idempotency_token = raw_idem or payload.client_incident_id
    for inc in db.incidents.values():
        if inc["user_id"] == user_id and inc["client_incident_id"] == idempotency_token:
            return inc

    # 2. N-10 Limit prank alerts per user per hour
    inc_allowed, inc_count = await redis_store.check_and_increment_rate_limit(
        f"inc_hourly:{user_id}",
        limit=settings.MAX_INCIDENTS_PER_HOUR,
        window_seconds=3600,
    )
    if not inc_allowed:
        db.record_audit(
            actor=user_id,
            action="incident_rate_limited",
            record=f"user:{user_id}",
            details={"hourly_count": inc_count},
        )
        raise ProblemException(
            status=status.HTTP_429_TOO_MANY_REQUESTS,
            title="Too many alerts triggered",
            code="INCIDENT_RATE_LIMITED",
            detail="Hourly emergency creation limit reached. Call 112 directly if in immediate danger.",
        )

    incident_id = f"inc_{uuid.uuid4().hex[:8]}"
    now = datetime.now(timezone.utc)
    now_iso = now.isoformat()
    maps_url = f"https://maps.google.com/?q={payload.latitude},{payload.longitude}"
    is_confirmed = payload.trigger != "ai_prompt_no_reply" and payload.confirmation != "unconfirmed_no_reply"
    ack_timeout = settings.ESCALATION_TIMER_SECONDS if is_confirmed else None
    ack_deadline = (now + timedelta(seconds=ack_timeout)).isoformat() if ack_timeout else None
    
    # Generate 128-bit secure public tracking token
    tracking_token = secrets.token_urlsafe(24)
    db.public_tokens[tracking_token] = {
        "incident_id": incident_id,
        "user_id": user_id,
        "created_at": now_iso,
        "is_active": True,
    }

    loc_eval = evaluate_location_fix(
        latitude=payload.latitude,
        longitude=payload.longitude,
        accuracy_m=payload.accuracy_m,
        at_iso=now_iso,
        client_outdoor=(
            {
                "latitude": payload.last_good_outdoor_lat,
                "longitude": payload.last_good_outdoor_lng,
                "accuracy_m": payload.last_good_outdoor_accuracy_m or 15.0,
                "at": payload.last_good_outdoor_at or now_iso,
            }
            if payload.last_good_outdoor_lat is not None and payload.last_good_outdoor_lng is not None
            else None
        ),
        now_utc=now,
    )

    # Store initial location fix
    loc_entry = {
        "latitude": payload.latitude,
        "longitude": payload.longitude,
        "accuracy_m": payload.accuracy_m,
        "speed": 0.0,
        "at": now_iso,
        "campus_zone_label": loc_eval["campus_zone_label"],
        "is_indoor_low_accuracy": loc_eval["is_indoor_low_accuracy"],
        "location_confidence": loc_eval["location_confidence"],
        "location_hint": loc_eval["location_hint"],
    }
    db.locations.append({"incident_id": incident_id, **loc_entry})
    db.latest_locations[incident_id] = loc_entry

    user_name = current_user.get("phone", "Wearer")
    user_record = db.users.get(user_id)
    if user_record:
        user_name = user_record.get("name", user_name)

    incident = {
        "id": incident_id,
        "user_id": user_id,
        "wearer_name": user_name,
        "wearer_phone": current_user.get("phone", ""),
        "client_incident_id": idempotency_token,
        "trigger": payload.trigger,
        "confirmation": payload.confirmation,
        "status": IncidentStatus.OPEN,
        "started_at": now_iso,
        "resolved_at": None,
        "outcome": None,
        "site_id": payload.site_id,
        "maps_url": maps_url,
        "tracking_token": tracking_token,
        "latest_location": loc_entry,
        "last_good_outdoor": loc_eval["last_good_outdoor"],
        "campus_zone_label": loc_eval["campus_zone_label"],
        "is_indoor_low_accuracy": loc_eval["is_indoor_low_accuracy"],
        "location_confidence": loc_eval["location_confidence"],
        "location_hint": loc_eval["location_hint"],
        "battery_level": payload.battery_level,
        "guard_visible": is_confirmed,
        "ack_timeout_seconds": ack_timeout,
        "ack_deadline_at": ack_deadline,
        "escalated_at": None,
        "fallback_112_triggered": False,
        "abuse_flagged": bool(user_record.get("abuse_flagged", False)) if user_record else False,
    }
    db.incidents[incident_id] = incident

    # Timeline entry (append-only)
    event_entry = {
        "id": f"evt_{uuid.uuid4().hex[:8]}",
        "incident_id": incident_id,
        "type": "incident.created",
        "actor": f"user:{user_id}",
        "data": {
            "trigger": payload.trigger,
            "confirmation": payload.confirmation,
            "latitude": payload.latitude,
            "longitude": payload.longitude,
            "guard_visible": is_confirmed,
            "ack_deadline_at": ack_deadline,
        },
        "at": now_iso,
    }
    db.incident_events.append(event_entry)

    # Real Alert Dispatch via FCM Push, Indian DLT SMS, and Voice Escalation (F-15 + D-02)
    dispatcher.build_incident_deliveries(incident)
    await dispatcher.process_incident_deliveries(incident_id)

    # Publish to Staff WebSocket (/ws/staff) ONLY when confirmed (D-02)
    if is_confirmed:
        await event_bus.publish(
            event_type="incident.created",
            incident_id=incident_id,
            data={
                "incident_id": incident_id,
                "wearer_name": user_name,
                "wearer_phone": current_user.get("phone", ""),
                "trigger": payload.trigger,
                "confirmation": payload.confirmation,
                "status": incident["status"],
                "latitude": payload.latitude,
                "longitude": payload.longitude,
                "accuracy_m": payload.accuracy_m,
                "last_good_outdoor": incident.get("last_good_outdoor"),
                "campus_zone_label": incident.get("campus_zone_label"),
                "is_indoor_low_accuracy": incident.get("is_indoor_low_accuracy"),
                "location_confidence": incident.get("location_confidence"),
                "location_hint": incident.get("location_hint"),
                "maps_url": maps_url,
                "tracking_url": f"/v1/t/{tracking_token}",
                "ack_timeout_seconds": ack_timeout,
                "ack_deadline_at": ack_deadline,
                "at": now_iso,
            },
            user_id=user_id,
            site_id=payload.site_id,
        )

    db.record_audit(actor=user_id, action="sos_incident_created", record=f"incident:{incident_id}")
    return incident

@router.post("/{incident_id}/escalate")
async def escalate_unconfirmed_incident(incident_id: str, current_user: Dict[str, Any] = Depends(get_current_user)):
    """D-02: Escalates an unconfirmed alert to the Campus Guard Desk and starts the SLA timer."""
    user_id = current_user["sub"]
    incident = db.incidents.get(incident_id)
    if not incident or incident["user_id"] != user_id:
        raise ProblemException(status=404, title="Incident not found", code="INCIDENT_NOT_FOUND")

    now = datetime.now(timezone.utc)
    now_iso = now.isoformat()
    ack_timeout = settings.ESCALATION_TIMER_SECONDS
    ack_deadline = (now + timedelta(seconds=ack_timeout)).isoformat()

    incident["guard_visible"] = True
    incident["confirmation"] = "confirmed_by_user"
    incident["ack_timeout_seconds"] = ack_timeout
    incident["ack_deadline_at"] = ack_deadline

    dispatcher.build_incident_deliveries(incident)
    await dispatcher.process_incident_deliveries(incident_id)

    await event_bus.publish(
        event_type="incident.created",
        incident_id=incident_id,
        data={
            "incident_id": incident_id,
            "wearer_name": incident.get("wearer_name"),
            "trigger": incident.get("trigger"),
            "confirmation": incident["confirmation"],
            "status": incident["status"],
            "ack_timeout_seconds": ack_timeout,
            "ack_deadline_at": ack_deadline,
            "at": now_iso,
        },
        site_id=incident.get("site_id"),
    )
    db.record_audit(actor=user_id, action="incident_escalated_to_guards", record=f"incident:{incident_id}")
    return incident

@router.get("", response_model=List[IncidentResponse])
def get_my_incidents(current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    user_incidents = [i for i in db.incidents.values() if i["user_id"] == user_id]
    user_incidents.sort(key=lambda x: x["started_at"], reverse=True)
    return user_incidents

@router.get("/{incident_id}")
def get_incident_detail(incident_id: str, current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    incident = db.incidents.get(incident_id)
    if not incident or incident["user_id"] != user_id:
        raise ProblemException(status=404, title="Incident not found", code="INCIDENT_NOT_FOUND")
        
    timeline = [e for e in db.incident_events if e["incident_id"] == incident_id]
    deliveries = [d for d in db.deliveries if d["incident_id"] == incident_id]
    
    return {
        "incident": incident,
        "timeline": timeline,
        "deliveries": deliveries,
        "latest_location": db.latest_locations.get(incident_id),
    }

@router.post("/{incident_id}/locations")
async def post_locations(
    incident_id: str,
    payload: LocationBatch,
    current_user: Dict[str, Any] = Depends(get_current_user),
):
    user_id = current_user["sub"]
    incident = db.incidents.get(incident_id)
    if not incident or incident["user_id"] != user_id:
        raise ProblemException(status=404, title="Incident not found", code="INCIDENT_NOT_FOUND")
        
    now = datetime.now(timezone.utc)
    now_iso = now.isoformat()
    last_pt = None
    last_eval = None
    prior_outdoor = incident.get("last_good_outdoor")
    for loc in payload.locations:
        loc_at = loc.at or now_iso
        client_out = (
            {
                "latitude": loc.last_good_outdoor_lat,
                "longitude": loc.last_good_outdoor_lng,
                "accuracy_m": loc.last_good_outdoor_accuracy_m or 15.0,
                "at": loc.last_good_outdoor_at or loc_at,
            }
            if loc.last_good_outdoor_lat is not None and loc.last_good_outdoor_lng is not None
            else None
        )
        loc_eval = evaluate_location_fix(
            latitude=loc.latitude,
            longitude=loc.longitude,
            accuracy_m=loc.accuracy_m,
            at_iso=loc_at,
            prior_outdoor=prior_outdoor,
            client_outdoor=client_out,
            now_utc=now,
        )
        prior_outdoor = loc_eval["last_good_outdoor"] or prior_outdoor
        pt = {
            "latitude": loc.latitude,
            "longitude": loc.longitude,
            "accuracy_m": loc.accuracy_m,
            "speed": loc.speed,
            "at": loc_at,
            "campus_zone_label": loc_eval["campus_zone_label"],
            "is_indoor_low_accuracy": loc_eval["is_indoor_low_accuracy"],
            "location_confidence": loc_eval["location_confidence"],
            "location_hint": loc_eval["location_hint"],
        }
        db.locations.append({"incident_id": incident_id, **pt})
        last_pt = pt
        last_eval = loc_eval

    if last_pt and last_eval:
        db.latest_locations[incident_id] = last_pt
        incident["latest_location"] = last_pt
        incident["last_good_outdoor"] = last_eval["last_good_outdoor"]
        incident["campus_zone_label"] = last_eval["campus_zone_label"]
        incident["is_indoor_low_accuracy"] = last_eval["is_indoor_low_accuracy"]
        incident["location_confidence"] = last_eval["location_confidence"]
        incident["location_hint"] = last_eval["location_hint"]
        incident["maps_url"] = f"https://maps.google.com/?q={last_pt['latitude']},{last_pt['longitude']}"

        # Real-time update to Staff WebSocket & Contacts
        await event_bus.publish(
            event_type="location.updated",
            incident_id=incident_id,
            data={
                "incident_id": incident_id,
                "location": last_pt,
                "last_good_outdoor": incident["last_good_outdoor"],
                "campus_zone_label": incident["campus_zone_label"],
                "is_indoor_low_accuracy": incident["is_indoor_low_accuracy"],
                "location_confidence": incident["location_confidence"],
                "location_hint": incident["location_hint"],
            },
            user_id=user_id,
            site_id=incident.get("site_id"),
        )
        db.persist_all()

    return {"success": True, "count": len(payload.locations)}

@router.post("/{incident_id}/cancel")
async def cancel_incident(
    incident_id: str,
    payload: IncidentCancelRequest,
    current_user: Dict[str, Any] = Depends(get_current_user),
):
    user_id = current_user["sub"]
    incident = db.incidents.get(incident_id)
    if not incident or incident["user_id"] != user_id:
        raise ProblemException(status=404, title="Incident not found", code="INCIDENT_NOT_FOUND")
        
    user = db.users.get(user_id)
    
    # Check if Covert Duress PIN was entered
    if is_duress_pin(payload.pin):
        # Covert Duress: The client screen shows "Cancelled", but backend silently escalates!
        incident["outcome"] = "Forced Duress Cancellation"
        transition_incident(incident["status"], IncidentStatus.ESCALATED)
        incident["status"] = IncidentStatus.ESCALATED
        
        await event_bus.publish(
            event_type="incident.escalated",
            incident_id=incident_id,
            data={
                "incident_id": incident_id,
                "status": "escalated",
                "alert": "CRITICAL: Forced Duress PIN Entered! Wearer in immediate danger under duress.",
            },
            site_id=incident.get("site_id"),
        )
        db.record_audit(actor=user_id, action="covert_duress_triggered", record=f"incident:{incident_id}")
        return {"success": True, "status": "cancelled", "message": "Incident marked cancelled"}

    # Normal PIN verification
    if user and user.get("pin_hash"):
        if not verify_pin(payload.pin, user["pin_hash"]):
            raise ProblemException(status=400, title="Invalid cancellation PIN", code="AUTH_PIN_MISMATCH")

    new_status = transition_incident(incident["status"], IncidentStatus.CANCELLED)
    incident["status"] = new_status
    incident["resolved_at"] = datetime.now(timezone.utc).isoformat()
    incident["outcome"] = payload.reason

    # N-10: Track repeated false/accidental cancellations and flag repeat abuse for human review
    if user:
        user["false_alarm_count"] = int(user.get("false_alarm_count", 0)) + 1
        if user["false_alarm_count"] >= settings.FALSE_ALARM_FLAG_THRESHOLD:
            user["abuse_flagged"] = True
            incident["abuse_flagged"] = True
            if not any(r["user_id"] == user_id and r["status"] == "pending_review" for r in db.abuse_reviews):
                db.abuse_reviews.append({
                    "id": f"rev_{uuid.uuid4().hex[:8]}",
                    "user_id": user_id,
                    "reason": f"Repeated false/cancelled SOS alerts ({user['false_alarm_count']})",
                    "false_alarm_count": user["false_alarm_count"],
                    "status": "pending_review",
                    "created_at": datetime.now(timezone.utc).isoformat(),
                })
            db.record_audit(actor=user_id, action="repeat_false_alarm_flagged", record=f"user:{user_id}")

    # Deactivate public tracking link
    if incident.get("tracking_token") in db.public_tokens:
        db.public_tokens[incident["tracking_token"]]["is_active"] = False

    await event_bus.publish(
        event_type="incident.updated",
        incident_id=incident_id,
        data={"incident_id": incident_id, "status": IncidentStatus.CANCELLED, "reason": payload.reason},
        user_id=user_id,
        site_id=incident.get("site_id"),
    )
    db.record_audit(actor=user_id, action="incident_cancelled", record=f"incident:{incident_id}")
    return {"success": True, "status": new_status, "message": "Incident cancelled by wearer"}

@router.post("/{incident_id}/resolve")
async def resolve_incident(
    incident_id: str,
    payload: IncidentResolveRequest,
    current_user: Dict[str, Any] = Depends(get_current_user),
):
    user_id = current_user["sub"]
    incident = db.incidents.get(incident_id)
    if not incident or incident["user_id"] != user_id:
        raise ProblemException(status=404, title="Incident not found", code="INCIDENT_NOT_FOUND")

    new_status = transition_incident(incident["status"], IncidentStatus.RESOLVED)
    incident["status"] = new_status
    incident["resolved_at"] = datetime.now(timezone.utc).isoformat()
    incident["outcome"] = payload.notes

    # Deactivate public tracking link
    if incident.get("tracking_token") in db.public_tokens:
        db.public_tokens[incident["tracking_token"]]["is_active"] = False

    await event_bus.publish(
        event_type="incident.updated",
        incident_id=incident_id,
        data={"incident_id": incident_id, "status": IncidentStatus.RESOLVED, "notes": payload.notes},
        user_id=user_id,
        site_id=incident.get("site_id"),
    )
    db.record_audit(actor=user_id, action="incident_resolved_safe", record=f"incident:{incident_id}")
    return {"success": True, "status": new_status, "message": "Incident marked safe"}
