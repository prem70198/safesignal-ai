import secrets
import uuid
from typing import Any, Dict, List
from fastapi import APIRouter, Depends, status

from ...core.database import db
from ...core.exceptions import ProblemException
from ...core.security import get_current_user
from .schemas import ContactCreate, ContactInviteResponse, ContactUpdate

router = APIRouter(prefix="", tags=["Contacts"])

@router.get("/contacts")
def list_contacts(current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    user_contacts = [c for c in db.contacts.values() if c["user_id"] == user_id]
    return user_contacts

@router.post("/contacts", status_code=status.HTTP_201_CREATED)
def add_contact(payload: ContactCreate, current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    contact_id = f"cnt_{uuid.uuid4().hex[:8]}"
    invite_token = secrets.token_urlsafe(16)
    
    # If set as primary, un-mark existing primary
    if payload.is_primary:
        for c in db.contacts.values():
            if c["user_id"] == user_id:
                c["is_primary"] = False
                
    contact = {
        "id": contact_id,
        "user_id": user_id,
        "name": payload.name.strip(),
        "phone": payload.phone.strip(),
        "relation": payload.relation.strip(),
        "is_primary": payload.is_primary,
        "is_campus_security": payload.is_campus_security,
        "fcm_token": payload.fcm_token,
        "status": "invited",  # invited, accepted, declined
        "invite_token": invite_token,
    }
    db.contacts[contact_id] = contact
    db.record_audit(actor=user_id, action="contact_added", record=f"contact:{contact_id}")
    return contact

@router.patch("/contacts/{contact_id}")
def update_contact(contact_id: str, payload: ContactUpdate, current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    contact = db.contacts.get(contact_id)
    if not contact or contact["user_id"] != user_id:
        raise ProblemException(status=404, title="Contact not found", code="CONTACT_NOT_FOUND")
        
    if payload.name is not None:
        contact["name"] = payload.name.strip()
    if payload.phone is not None:
        contact["phone"] = payload.phone.strip()
    if payload.relation is not None:
        contact["relation"] = payload.relation.strip()
    if payload.is_primary is not None:
        if payload.is_primary:
            for c in db.contacts.values():
                if c["user_id"] == user_id:
                    c["is_primary"] = False
        contact["is_primary"] = payload.is_primary
        
    db.record_audit(actor=user_id, action="contact_updated", record=f"contact:{contact_id}")
    return contact

@router.delete("/contacts/{contact_id}")
def delete_contact(contact_id: str, current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    contact = db.contacts.get(contact_id)
    if not contact or contact["user_id"] != user_id:
        raise ProblemException(status=404, title="Contact not found", code="CONTACT_NOT_FOUND")
        
    del db.contacts[contact_id]
    db.record_audit(actor=user_id, action="contact_deleted", record=f"contact:{contact_id}")
    return {"success": True, "message": "Contact removed successfully"}

@router.post("/contact-invites/{token}/accept")
def respond_to_invite(token: str, payload: ContactInviteResponse):
    """Public endpoint: Allows invited family/friend to accept or decline emergency contact role."""
    matched_contact = None
    for c in db.contacts.values():
        if c.get("invite_token") == token:
            matched_contact = c
            break
            
    if not matched_contact:
        raise ProblemException(status=404, title="Invalid invitation token", code="INVITE_NOT_FOUND")
        
    matched_contact["status"] = "accepted" if payload.accepted else "declined"
    db.record_audit(
        actor=matched_contact["phone"],
        action="invite_status_changed",
        record=f"contact:{matched_contact['id']}",
        details={"status": matched_contact["status"]},
    )
    return {
        "success": True,
        "message": f"Emergency contact status updated to {matched_contact['status']}",
        "contact": matched_contact,
    }
