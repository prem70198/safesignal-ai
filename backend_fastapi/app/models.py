from pydantic import BaseModel, Field
from typing import Optional, List
from datetime import datetime

class IncidentCreate(BaseModel):
    wearer_name: str = Field(..., example="Ananya Sharma")
    phone: str = Field(..., example="+91 98765 43210")
    latitude: float = Field(..., example=18.5204)
    longitude: float = Field(..., example=73.8567)
    trigger_type: str = Field(default="MANUAL_SOS", example="MANUAL_SOS")
    confirmation_status: str = Field(default="CONFIRMED_BY_USER", example="CONFIRMED_BY_USER")
    accuracy: Optional[float] = Field(default=8.5, example=8.5)
    battery_level: Optional[int] = Field(default=85, example=85)

class IncidentResponse(BaseModel):
    id: str
    wearer_name: str
    phone: str
    latitude: float
    longitude: float
    trigger_type: str
    confirmation_status: str
    status: str  # "ACTIVE", "RESOLVED", "CRITICAL_DURESS"
    created_at: str
    maps_url: str
    accuracy: float
    battery_level: int
    dispatched: bool = False

class LocationUpdate(BaseModel):
    latitude: float
    longitude: float
    accuracy: Optional[float] = 6.0

class ResolveRequest(BaseModel):
    pin: str = Field(..., example="1234")
    false_alarm: Optional[bool] = None
    note: Optional[str] = None

class SmsOutboxItem(BaseModel):
    id: str
    recipient: str
    phone: str
    body: str
    status: str
    sent_at: str
    maps_url: str

class AuthOtpRequest(BaseModel):
    phone: str

class AuthVerifyRequest(BaseModel):
    phone: str
    code: str
