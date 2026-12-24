import hashlib
import uuid
from datetime import datetime, timezone
from typing import Any, Dict
from fastapi import APIRouter, Depends, status

from ...core.database import db
from ...core.exceptions import ProblemException
from ...core.security import get_current_user
from .schemas import DeviceHeartbeatRequest, DeviceRegisterRequest

router = APIRouter(prefix="", tags=["Devices"])

@router.post("/devices", status_code=status.HTTP_201_CREATED)
def register_device(payload: DeviceRegisterRequest, current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    device_id = f"dev_{uuid.uuid4().hex[:8]}"
    
    # Store proof of ownership hashed with SHA-256
    secret_hash = hashlib.sha256(payload.secret_code.strip().encode("utf-8")).hexdigest()
    
    device = {
        "id": device_id,
        "user_id": user_id,
        "serial": payload.serial_number.strip(),
        "secret_hash": secret_hash,
        "fw_version": payload.fw_version,
        "model_version": payload.model_version,
        "ble_address": payload.ble_address,
        "service_uuid": payload.service_uuid,
        "bonded": payload.bonded,
        "battery": 95,
        "last_seen": datetime.now(timezone.utc).isoformat(),
        "registered_at": datetime.now(timezone.utc).isoformat(),
        "status": "connected",
    }
    db.devices[device_id] = device
    db.record_audit(actor=user_id, action="badge_registered", record=f"device:{device_id}")
    return {
        "id": device["id"],
        "serial": device["serial"],
        "fw_version": device["fw_version"],
        "model_version": device["model_version"],
        "ble_address": device["ble_address"],
        "service_uuid": device["service_uuid"],
        "bonded": device["bonded"],
        "battery": device["battery"],
        "status": device["status"],
    }

@router.get("/devices")
def list_devices(current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    user_devices = [
        {
            "id": d["id"],
            "serial": d["serial"],
            "fw_version": d["fw_version"],
            "model_version": d["model_version"],
            "battery": d["battery"],
            "last_seen": d["last_seen"],
            "status": d.get("status", "connected"),
        }
        for d in db.devices.values()
        if d["user_id"] == user_id
    ]
    return user_devices

@router.post("/devices/{device_id}/heartbeat")
def device_heartbeat(device_id: str, payload: DeviceHeartbeatRequest, current_user: Dict[str, Any] = Depends(get_current_user)):
    user_id = current_user["sub"]
    device = db.devices.get(device_id)
    if not device or device["user_id"] != user_id:
        raise ProblemException(status=404, title="Device not found", code="DEVICE_NOT_FOUND")
        
    device["battery"] = payload.battery_percentage
    device["last_seen"] = datetime.now(timezone.utc).isoformat()
    if payload.fw_version:
        device["fw_version"] = payload.fw_version
    if payload.model_version:
        device["model_version"] = payload.model_version
    device["health_flags"] = payload.health_flags
    db.persist_all()

    return {
        "success": True,
        "device_id": device_id,
        "battery": device["battery"],
        "recorded_at": device["last_seen"],
    }

@router.get("/models/latest")
def get_latest_model():
    """Returns metadata and download link for the latest signed on-device TFLite model."""
    live_model = None
    for m in db.model_versions.values():
        if m.get("status") == "live":
            live_model = m
            break
            
    if not live_model:
        raise ProblemException(status=404, title="No live model available", code="MODEL_NOT_FOUND")
        
    return live_model
