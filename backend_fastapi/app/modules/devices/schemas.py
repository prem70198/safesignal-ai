from typing import Optional
from pydantic import BaseModel, Field

class DeviceRegisterRequest(BaseModel):
    serial_number: str = Field(..., description="e.g. SS-BADGE-C3-8941")
    secret_code: str = Field(..., description="Scanned or bonded shared secret for badge HMAC auth")
    fw_version: str = Field("1.0.0")
    model_version: str = Field("2.1.0-tflite")
    ble_address: Optional[str] = None
    service_uuid: Optional[str] = None
    bonded: bool = True

class DeviceHeartbeatRequest(BaseModel):
    battery_percentage: int = Field(..., ge=0, le=100)
    fw_version: Optional[str] = None
    model_version: Optional[str] = None
    health_flags: Optional[dict] = Field(default_factory=lambda: {"mic_ok": True, "imu_ok": True, "ble_ok": True})
