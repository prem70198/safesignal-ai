import uuid
from datetime import datetime, timezone
from typing import Any, Dict
from fastapi import APIRouter, Depends, status

from ...core.database import db
from ...core.exceptions import ProblemException
from ...core.security import get_current_user, hash_pin, verify_pin
from .schemas import ConsentRecordRequest, PinUpdateRequest, UserProfileUpdate

router = APIRouter(prefix="/me", tags=["Users"])

@router.get("")
def get_profile(current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    user = db.users.get(user_id)
    if not user or user.get("deleted_at"):
        raise ProblemException(status=404, title="User not found", code="USER_NOT_FOUND")
        
    # Get active consents
    user_consents = [c for c in db.consents if c["user_id"] == user_id]
    
    return {
        "id": user["id"],
        "name": user["name"],
        "phone": user["phone"],
        "email": user.get("email"),
        "language": user["language"],
        "created_at": user["created_at"],
        "consents": user_consents,
    }

@router.patch("")
def update_profile(payload: UserProfileUpdate, current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    user = db.users.get(user_id)
    if not user or user.get("deleted_at"):
        raise ProblemException(status=404, title="User not found", code="USER_NOT_FOUND")
        
    if payload.name is not None:
        user["name"] = payload.name.strip()
    if payload.language is not None:
        user["language"] = payload.language
        
    db.record_audit(actor=user_id, action="profile_updated", record=f"user:{user_id}")
    return user

@router.put("/pin")
def update_safety_pin(payload: PinUpdateRequest, current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    user = db.users.get(user_id)
    if not user or user.get("deleted_at"):
        raise ProblemException(status=404, title="User not found", code="USER_NOT_FOUND")
        
    # If user already has a PIN and supplied current_pin, verify
    if user.get("pin_hash") and payload.current_pin:
        if not verify_pin(payload.current_pin, user["pin_hash"]):
            raise ProblemException(
                status=status.HTTP_400_BAD_REQUEST,
                title="Invalid current PIN",
                code="AUTH_PIN_MISMATCH",
            )
            
    user["pin_hash"] = hash_pin(payload.new_pin)
    db.record_audit(actor=user_id, action="safety_pin_updated", record=f"user:{user_id}")
    return {"success": True, "message": "Safety PIN updated and securely re-hashed"}

PRIVACY_NOTICE_VERSION = "2026-12-09.v1"

@router.get("/privacy-notice")
def get_privacy_notice():
    """Plain-language DPDP notice & single audio-upload exception parity endpoint (N-02 / N-04)."""
    return {
        "version": PRIVACY_NOTICE_VERSION,
        "listening_mode": "opt_in_guard_mode",
        "adult_only_pilot": True,
        "summary": (
            "SafeSignal listens only when you explicitly start Guard Mode from the foreground. "
            "Ambient sound and nearby bystander voices are processed ephemerally in phone RAM on-device "
            "and discarded immediately. Zero raw audio leaves your phone in normal use."
        ),
        "single_audio_exception": {
            "consent_type": "ai_feedback_clip_share",
            "default_enabled": False,
            "rule": (
                "A short clip (max 5s) leaves the phone ONLY if you answer a post-alert feedback prompt, "
                "enable the separate opt-in consent switch, and confirm upload for that event."
            ),
            "retention_days": 30,
            "withdrawal_path": "Revoke 'ai_feedback_clip_share' consent or call DELETE /v1/me to erase clips immediately.",
        },
        "legal_signoff_status": "PENDING_COUNSEL_REVIEW",
    }

@router.post("/consents")
def record_consent(payload: ConsentRecordRequest, current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    
    # DPDP Act: Append-only consent ledger, never overwritten
    consent_entry = {
        "id": f"cns_{uuid.uuid4().hex[:8]}",
        "user_id": user_id,
        "type": payload.type,
        "version": payload.version,
        "granted": payload.granted,
        "at": datetime.now(timezone.utc).isoformat(),
    }
    db.consents.append(consent_entry)

    # N-02 / D-04: Withdrawing feedback clip consent erases uploaded clips immediately
    clips_deleted = 0
    if payload.type == "ai_feedback_clip_share" and not payload.granted:
        to_del = [cid for cid, clip in db.ai_feedback_clips.items() if clip["user_id"] == user_id]
        for cid in to_del:
            del db.ai_feedback_clips[cid]
        clips_deleted = len(to_del)

    db.record_audit(
        actor=user_id,
        action="consent_recorded",
        record=f"consent:{consent_entry['id']}",
        details={"type": payload.type, "version": payload.version, "granted": payload.granted, "clips_deleted": clips_deleted},
    )
    return {"success": True, "consent": consent_entry, "clips_deleted": clips_deleted}

@router.delete("")
def delete_account(current_user: Dict[str, Any] = Depends(get_current_user)):
    """DPDP Act Right to Erasure: Soft-deletes user profile and wipes clips/contacts."""
    user_id = current_user["sub"]
    user = db.users.get(user_id)
    if user:
        user["deleted_at"] = datetime.now(timezone.utc).isoformat()
        user["name"] = "[DELETED_USER]"
        user["phone"] = "[DELETED_PHONE]"
        user["pin_hash"] = ""
        
    # Remove associated contacts and uploaded feedback clips (D-04 / N-02)
    to_del_contacts = [c_id for c_id, c in db.contacts.items() if c["user_id"] == user_id]
    for c_id in to_del_contacts:
        del db.contacts[c_id]

    to_del_clips = [cid for cid, clip in db.ai_feedback_clips.items() if clip["user_id"] == user_id]
    for cid in to_del_clips:
        del db.ai_feedback_clips[cid]
        
    db.record_audit(
        actor=user_id,
        action="user_account_deleted",
        record=f"user:{user_id}",
        details={"deleted_clips": len(to_del_clips)},
    )
    return {"success": True, "message": "Your SafeSignal account and sensitive data have been erased"}

@router.get("/export")
def export_user_data(current_user: Dict[str, Any] = Depends(get_current_user)):
    """DPDP Act Data Portability: Exports complete JSON profile and audit logs."""
    user_id = current_user["sub"]
    user = db.users.get(user_id, {})
    user_contacts = [c for c in db.contacts.values() if c["user_id"] == user_id]
    user_consents = [c for c in db.consents if c["user_id"] == user_id]
    user_incidents = [i for i in db.incidents.values() if i["user_id"] == user_id]
    
    db.record_audit(actor=user_id, action="dpdp_data_exported", record=f"user:{user_id}")
    return {
        "export_timestamp": datetime.now(timezone.utc).isoformat(),
        "user_profile": {
            "id": user.get("id"),
            "name": user.get("name"),
            "phone": user.get("phone"),
            "language": user.get("language"),
            "created_at": user.get("created_at"),
        },
        "consents": user_consents,
        "contacts": user_contacts,
        "incidents_count": len(user_incidents),
    }
