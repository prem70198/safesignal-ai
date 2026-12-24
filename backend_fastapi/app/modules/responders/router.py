import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional
from fastapi import APIRouter, Depends, Query, status

from ...core.config import settings
from ...core.database import db
from ...core.events import event_bus
from ...core.exceptions import ProblemException
from ...core.security import assert_staff_site_access, get_current_staff_user
from ..incidents.state_machine import IncidentStatus, transition_incident
from .schemas import StaffAckRequest, StaffAssignRequest, StaffCloseRequest, StaffNoteRequest

router = APIRouter(prefix="/staff", tags=["Staff & Responders"])

@router.get("/sites")
def list_sites(staff_user: Dict[str, Any] = Depends(get_current_staff_user)):
    assigned = staff_user.get("assigned_sites", [])
    if not assigned or staff_user.get("role") in ["supervisor", "admin"]:
        return list(db.sites.values())
    return [s for s in db.sites.values() if s["id"] in assigned]

@router.get("/incidents")
def list_staff_incidents(
    site_id: Optional[str] = Query(None),
    status_filter: Optional[str] = Query(None, alias="status"),
    staff_user: Dict[str, Any] = Depends(get_current_staff_user),
):
    assigned_sites = staff_user.get("assigned_sites", [])
    is_elevated = staff_user.get("role") in ["supervisor", "police_operator", "admin"]
    
    site_val = site_id if isinstance(site_id, str) and site_id.strip() else None
    status_val = status_filter if isinstance(status_filter, str) and status_filter.strip() else None

    results = []
    for inc in db.incidents.values():
        # D-02: Unconfirmed AI alerts notify trusted contacts only until escalated
        if not inc.get("guard_visible", True):
            continue
        if not is_elevated and assigned_sites and inc.get("site_id") not in assigned_sites:
            continue
        if site_val and inc.get("site_id") != site_val:
            continue
        if status_val and inc.get("status") != status_val:
            continue
            
        # Mask phone number for guards prior to acknowledgment per Section 10
        item = dict(inc)
        if staff_user.get("role") == "guard" and inc.get("status") == IncidentStatus.OPEN:
            item["wearer_phone"] = item["wearer_phone"][:3] + "******" + item["wearer_phone"][-2:]
        results.append(item)
        
    results.sort(key=lambda x: x["started_at"], reverse=True)
    return results

@router.get("/incidents/{incident_id}")
def get_incident_dossier(incident_id: str, staff_user: Dict[str, Any] = Depends(get_current_staff_user)):
    incident = db.incidents.get(incident_id)
    if not incident:
        raise ProblemException(status=404, title="Incident not found", code="INCIDENT_NOT_FOUND")
    assert_staff_site_access(staff_user, incident.get("site_id"))
        
    timeline = [e for e in db.incident_events if e["incident_id"] == incident_id]
    assignments = [a for a in db.assignments if a["incident_id"] == incident_id]
    deliveries = [d for d in db.deliveries if d["incident_id"] == incident_id]
    
    # Audit staff view
    db.record_audit(actor=staff_user["sub"], action="staff_viewed_incident", record=f"incident:{incident_id}")
    
    return {
        "incident": incident,
        "timeline": timeline,
        "assignments": assignments,
        "deliveries": deliveries,
        "latest_location": db.latest_locations.get(incident_id),
    }

@router.post("/incidents/{incident_id}/ack")
async def acknowledge_incident(
    incident_id: str,
    payload: StaffAckRequest,
    staff_user: Dict[str, Any] = Depends(get_current_staff_user),
):
    incident = db.incidents.get(incident_id)
    if not incident:
        raise ProblemException(status=404, title="Incident not found", code="INCIDENT_NOT_FOUND")
    assert_staff_site_access(staff_user, incident.get("site_id"))
        
    new_status = transition_incident(incident["status"], IncidentStatus.ACKNOWLEDGED)
    incident["status"] = new_status
    
    now_iso = datetime.now(timezone.utc).isoformat()
    staff_name = staff_user.get("phone", "Guard Desk")
    
    # Timeline
    db.incident_events.append({
        "id": f"evt_{uuid.uuid4().hex[:8]}",
        "incident_id": incident_id,
        "type": "staff.acknowledged",
        "actor": f"staff:{staff_user['sub']}",
        "data": {"by": staff_name, "notes": payload.notes},
        "at": now_iso,
    })
    
    # Push acknowledgment to Wearer WebSocket (/ws/me)
    await event_bus.publish(
        event_type="staff.acknowledged",
        incident_id=incident_id,
        data={
            "incident_id": incident_id,
            "status": IncidentStatus.ACKNOWLEDGED,
            "by": staff_name,
            "message": "Campus security desk has acknowledged your emergency and is responding.",
        },
        user_id=incident["user_id"],
        site_id=incident.get("site_id"),
    )
    
    db.record_audit(actor=staff_user["sub"], action="incident_acknowledged", record=f"incident:{incident_id}")
    return {"success": True, "status": new_status, "acknowledged_by": staff_name}

@router.post("/incidents/{incident_id}/assign")
async def assign_responder(
    incident_id: str,
    payload: StaffAssignRequest,
    staff_user: Dict[str, Any] = Depends(get_current_staff_user),
):
    incident = db.incidents.get(incident_id)
    if not incident:
        raise ProblemException(status=404, title="Incident not found", code="INCIDENT_NOT_FOUND")
    assert_staff_site_access(staff_user, incident.get("site_id"))
        
    new_status = transition_incident(incident["status"], IncidentStatus.ASSIGNED)
    incident["status"] = new_status
    
    now_iso = datetime.now(timezone.utc).isoformat()
    assignment = {
        "id": f"asg_{uuid.uuid4().hex[:8]}",
        "incident_id": incident_id,
        "assigned_by": staff_user["sub"],
        "assigned_to_id": payload.assigned_staff_id,
        "assigned_to_name": payload.assigned_staff_name,
        "at": now_iso,
    }
    db.assignments.append(assignment)
    
    # Notify wearer of responder
    await event_bus.publish(
        event_type="staff.assigned",
        incident_id=incident_id,
        data={
            "incident_id": incident_id,
            "status": IncidentStatus.ASSIGNED,
            "responder": payload.assigned_staff_name,
        },
        user_id=incident["user_id"],
        site_id=incident.get("site_id"),
    )
    
    db.record_audit(actor=staff_user["sub"], action="incident_assigned", record=f"incident:{incident_id}")
    return {"success": True, "status": new_status, "assignment": assignment}

@router.post("/incidents/{incident_id}/notes")
def add_incident_note(
    incident_id: str,
    payload: StaffNoteRequest,
    staff_user: Dict[str, Any] = Depends(get_current_staff_user),
):
    incident = db.incidents.get(incident_id)
    if not incident:
        raise ProblemException(status=404, title="Incident not found", code="INCIDENT_NOT_FOUND")
    assert_staff_site_access(staff_user, incident.get("site_id"))
        
    note_entry = {
        "id": f"evt_{uuid.uuid4().hex[:8]}",
        "incident_id": incident_id,
        "type": "staff.note",
        "actor": f"staff:{staff_user['sub']}",
        "data": {"note": payload.content.strip()},
        "at": datetime.now(timezone.utc).isoformat(),
    }
    db.incident_events.append(note_entry)
    db.record_audit(actor=staff_user["sub"], action="incident_note_added", record=f"incident:{incident_id}")
    return {"success": True, "note": note_entry}

@router.post("/incidents/{incident_id}/close")
async def close_incident(
    incident_id: str,
    payload: StaffCloseRequest,
    staff_user: Dict[str, Any] = Depends(get_current_staff_user),
):
    incident = db.incidents.get(incident_id)
    if not incident:
        raise ProblemException(status=404, title="Incident not found", code="INCIDENT_NOT_FOUND")
    assert_staff_site_access(staff_user, incident.get("site_id"))
        
    new_status = transition_incident(incident["status"], IncidentStatus.CLOSED)
    incident["status"] = new_status
    incident["outcome"] = payload.outcome
    incident["closed_at"] = datetime.now(timezone.utc).isoformat()
    incident["closed_by"] = staff_user["sub"]
    
    await event_bus.publish(
        event_type="incident.closed",
        incident_id=incident_id,
        data={"incident_id": incident_id, "status": IncidentStatus.CLOSED, "outcome": payload.outcome},
        user_id=incident["user_id"],
        site_id=incident.get("site_id"),
    )
    
    db.record_audit(actor=staff_user["sub"], action="incident_closed", record=f"incident:{incident_id}")
    return {"success": True, "status": new_status, "outcome": payload.outcome}

@router.get("/response-policy")
def get_response_policy(staff_user: Dict[str, Any] = Depends(get_current_staff_user)):
    """Returns active N-06 / D-07 campus responder SLA & 112 fallback policy."""
    return {
        "policy_doc": "docs/CAMPUS_RESPONSE_POLICY.md",
        "security_owner": "TBD - Confirm Campus Chief Security Officer",
        "staffed_hours_window": "TBD - Confirm Gate Desk shift roster",
        "primary_security_phone": settings.CAMPUS_SECURITY_PHONE,
        "national_emergency_phone": settings.NATIONAL_EMERGENCY_PHONE,
        "ack_timeout_seconds": settings.ESCALATION_TIMER_SECONDS,
        "fallback_action": "Supervisor calls 112 with live GPS coordinates if unacknowledged before ack_deadline_at.",
    }

@router.post("/incidents/check-escalations")
async def check_escalation_timers(
    as_of_iso: Optional[str] = Query(None, description="Optional ISO timestamp override for deterministic SLA verification"),
    staff_user: Dict[str, Any] = Depends(get_current_staff_user),
):
    """
    N-06: Checks active unacknowledged incidents past ack_deadline_at and escalates to supervisor + 112 fallback.
    """
    as_of_str = as_of_iso if isinstance(as_of_iso, str) and as_of_iso.strip() else None
    now = datetime.fromisoformat(as_of_str) if as_of_str else datetime.now(timezone.utc)
    if now.tzinfo is None:
        now = now.replace(tzinfo=timezone.utc)

    escalated_ids: List[str] = []
    for incident in db.incidents.values():
        if not incident.get("guard_visible", True):
            continue
        if incident["status"] not in [IncidentStatus.OPEN, IncidentStatus.NOTIFIED]:
            continue
        deadline_str = incident.get("ack_deadline_at")
        if not deadline_str:
            continue

        deadline = datetime.fromisoformat(deadline_str)
        if deadline.tzinfo is None:
            deadline = deadline.replace(tzinfo=timezone.utc)

        if now >= deadline:
            new_status = transition_incident(incident["status"], IncidentStatus.ESCALATED)
            incident["status"] = new_status
            incident["escalated_at"] = now.isoformat()
            incident["fallback_112_triggered"] = True

            db.incident_events.append({
                "id": f"evt_{uuid.uuid4().hex[:8]}",
                "incident_id": incident["id"],
                "type": "incident.escalated",
                "actor": "system:sla_timer",
                "data": {
                    "reason": "No guard acknowledgment before ack_deadline_at",
                    "fallback_112_triggered": True,
                    "call_112": settings.NATIONAL_EMERGENCY_PHONE,
                },
                "at": now.isoformat(),
            })

            await event_bus.publish(
                event_type="incident.escalated",
                incident_id=incident["id"],
                data={
                    "incident_id": incident["id"],
                    "status": IncidentStatus.ESCALATED,
                    "fallback_112_triggered": True,
                    "alert": "SLA BREACH: Unacknowledged alert escalated to Supervisor & 112 fallback.",
                },
                user_id=incident["user_id"],
                site_id=incident.get("site_id"),
            )
            db.record_audit(
                actor="system:sla_timer",
                action="sla_escalation_112_triggered",
                record=f"incident:{incident['id']}",
            )
            escalated_ids.append(incident["id"])

    return {"checked_at": now.isoformat(), "escalated_count": len(escalated_ids), "escalated_ids": escalated_ids}


@router.get("/abuse-reviews")
def list_abuse_reviews(staff_user: Dict[str, Any] = Depends(get_current_staff_user)):
    """N-10 Human review queue for accounts flagged for repeat false alerts."""
    return db.abuse_reviews
