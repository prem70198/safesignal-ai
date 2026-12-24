import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict
from fastapi import APIRouter, Depends, status

from ...core.config import settings
from ...core.database import db
from ...core.exceptions import ProblemException
from ...core.security import get_current_user
from .schemas import AiFeedbackClipUpload, AiFeedbackCreate, AiPromptEventCreate

router = APIRouter(prefix="/ai", tags=["AI Feedback"])

@router.post("/prompt-events", status_code=status.HTTP_201_CREATED)
def record_prompt_event(payload: AiPromptEventCreate, current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    event_id = f"aip_{uuid.uuid4().hex[:8]}"
    
    entry = {
        "id": event_id,
        "user_id": user_id,
        "device_id": payload.device_id,
        "model_version": payload.model_version,
        "trigger_signal": payload.trigger_signal,
        "shown_at": payload.shown_at,
        "reply": payload.reply,
        "reply_ms": payload.reply_ms,
        "recorded_at": datetime.now(timezone.utc).isoformat(),
    }
    db.ai_prompt_events[event_id] = entry
    db.record_audit(actor=user_id, action="ai_prompt_event_recorded", record=f"ai_prompt:{event_id}")
    return entry

@router.post("/feedback", status_code=status.HTTP_201_CREATED)
def record_ai_feedback(payload: AiFeedbackCreate, current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    
    prompt_event = db.ai_prompt_events.get(payload.prompt_event_id)
    if not prompt_event:
        raise ProblemException(status=404, title="Prompt event not found", code="AI_EVENT_NOT_FOUND")
        
    feedback_id = f"aif_{uuid.uuid4().hex[:8]}"
    feedback_entry = {
        "id": feedback_id,
        "prompt_event_id": payload.prompt_event_id,
        "user_id": user_id,
        "false_alarm": payload.false_alarm,
        "notes": payload.notes,
        "recorded_at": datetime.now(timezone.utc).isoformat(),
    }
    db.ai_feedback.append(feedback_entry)

    # N-10: Repeated false alarms count toward prank/abuse review flagging
    if payload.false_alarm and user_id in db.users:
        usr = db.users[user_id]
        usr["false_alarm_count"] = int(usr.get("false_alarm_count", 0)) + 1
        if usr["false_alarm_count"] >= settings.FALSE_ALARM_FLAG_THRESHOLD:
            usr["abuse_flagged"] = True
            if not any(r["user_id"] == user_id and r["status"] == "pending_review" for r in db.abuse_reviews):
                db.abuse_reviews.append({
                    "id": f"rev_{uuid.uuid4().hex[:8]}",
                    "user_id": user_id,
                    "reason": f"Repeated false alarm feedback ({usr['false_alarm_count']} occurrences)",
                    "false_alarm_count": usr["false_alarm_count"],
                    "status": "pending_review",
                    "created_at": datetime.now(timezone.utc).isoformat(),
                })
            db.record_audit(actor=user_id, action="repeat_false_alarm_flagged", record=f"user:{user_id}")

    db.record_audit(actor=user_id, action="ai_feedback_submitted", record=f"ai_feedback:{feedback_id}")
    return {"success": True, "message": "Feedback submitted to retraining queue", "feedback": feedback_entry}

def _has_active_consent(user_id: str, consent_type: str) -> bool:
    user_entries = [c for c in db.consents if c["user_id"] == user_id and c["type"] == consent_type]
    if not user_entries:
        return False
    return bool(user_entries[-1].get("granted", False))

@router.post("/feedback/{feedback_id}/clip", status_code=status.HTTP_201_CREATED)
def upload_feedback_clip(
    feedback_id: str,
    payload: AiFeedbackClipUpload,
    current_user: Dict[str, Any] = Depends(get_current_user),
):
    """
    Single explicit audio exception (N-02 / D-04):
    Short clip accepted ONLY if user answered feedback AND holds an active revocable
    consent for 'ai_feedback_clip_share' AND confirmed sharing for this item.
    """
    user_id = current_user["sub"]

    if not payload.explicit_user_confirm:
        raise ProblemException(
            status=status.HTTP_403_FORBIDDEN,
            title="Explicit user confirmation required",
            code="FEEDBACK_CLIP_CONFIRM_REQUIRED",
            detail="Feedback audio clip may be shared only after answering and confirming feedback.",
        )

    if not _has_active_consent(user_id, "ai_feedback_clip_share"):
        raise ProblemException(
            status=status.HTTP_403_FORBIDDEN,
            title="Feedback clip consent required",
            code="FEEDBACK_CLIP_CONSENT_REQUIRED",
            detail="Optional consent switch 'ai_feedback_clip_share' is off or revoked. Audio stays on device.",
        )

    matched_fb = next(
        (fb for fb in db.ai_feedback if fb["id"] == feedback_id and fb["user_id"] == user_id),
        None,
    )
    if not matched_fb:
        raise ProblemException(status=404, title="Feedback entry not found", code="AI_FEEDBACK_NOT_FOUND")

    now = datetime.now(timezone.utc)
    clip_id = f"clip_{uuid.uuid4().hex[:8]}"
    clip_record = {
        "id": clip_id,
        "feedback_id": feedback_id,
        "user_id": user_id,
        "duration_ms": payload.duration_ms,
        "sample_rate_hz": payload.sample_rate_hz,
        "clip_sha256": payload.clip_sha256,
        "storage_encryption": "AES-256-GCM",
        "created_at": now.isoformat(),
        "retention_expires_at": (now + timedelta(days=30)).isoformat(),
    }
    db.ai_feedback_clips[clip_id] = clip_record
    db.record_audit(
        actor=user_id,
        action="ai_feedback_clip_uploaded",
        record=f"ai_clip:{clip_id}",
        details={"feedback_id": feedback_id, "retention_days": 30},
    )
    return {
        "success": True,
        "clip": clip_record,
        "retention_policy": "Stored encrypted for up to 30 days; erased immediately upon consent withdrawal or DELETE /v1/me.",
    }
