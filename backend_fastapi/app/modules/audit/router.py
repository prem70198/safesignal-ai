from typing import Any, Dict, List
from fastapi import APIRouter, Depends

from ...core.database import db
from ...core.security import get_current_user

router = APIRouter(prefix="/audit", tags=["Audit"])

@router.get("/my-logs")
def get_user_audit_logs(current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    # Return user-facing audit logs
    user_logs = [
        entry for entry in db.audit_log
        if entry["actor"] == user_id or f"user:{user_id}" in entry["record"]
    ]
    return user_logs

@router.get("/system-logs")
def get_system_audit_logs(current_user: Dict[str, Any] = Depends(get_current_user)):
    # Admin / supervisor inspection
    return db.audit_log[-100:]
