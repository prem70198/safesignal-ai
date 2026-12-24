from datetime import datetime
from typing import Any, Dict, List, Optional
from pydantic import BaseModel, Field

class IncidentCreate(BaseModel):
    client_incident_id: str = Field(..., description="Unique client generated UUID for idempotency")
    trigger: str = Field(..., description="manual_sos, badge_button, ai_prompt_confirmed, ai_prompt_no_reply")
    confirmation: str = Field("confirmed_by_user", description="confirmed_by_user, unconfirmed_no_reply")
    latitude: float = Field(...)
    longitude: float = Field(...)
    accuracy_m: float = Field(8.0)
    battery_level: Optional[int] = Field(85)
    site_id: Optional[str] = "site_campus_pune"
    last_good_outdoor_lat: Optional[float] = None
    last_good_outdoor_lng: Optional[float] = None
    last_good_outdoor_accuracy_m: Optional[float] = None
    last_good_outdoor_at: Optional[str] = None

class LocationPoint(BaseModel):
    latitude: float
    longitude: float
    accuracy_m: float = 5.0
    speed: Optional[float] = 0.0
    at: Optional[str] = None
    last_good_outdoor_lat: Optional[float] = None
    last_good_outdoor_lng: Optional[float] = None
    last_good_outdoor_accuracy_m: Optional[float] = None
    last_good_outdoor_at: Optional[str] = None

class LocationBatch(BaseModel):
    locations: List[LocationPoint]

class IncidentCancelRequest(BaseModel):
    pin: str
    reason: Optional[str] = "Accidental trigger / User marked false alarm"

class IncidentResolveRequest(BaseModel):
    notes: Optional[str] = "User reached safe location / emergency ended"

class IncidentResponse(BaseModel):
    id: str
    user_id: str
    client_incident_id: str
    trigger: str
    confirmation: str
    status: str
    started_at: str
    resolved_at: Optional[str] = None
    outcome: Optional[str] = None
    site_id: Optional[str] = None
    maps_url: str
    latest_location: Optional[dict] = None
    last_good_outdoor: Optional[dict] = None
    campus_zone_label: Optional[str] = None
    is_indoor_low_accuracy: bool = False
    location_confidence: str = "high"
    location_hint: Optional[str] = None
    tracking_token: Optional[str] = None
    guard_visible: bool = True
    ack_timeout_seconds: Optional[int] = None
    ack_deadline_at: Optional[str] = None
    escalated_at: Optional[str] = None
    fallback_112_triggered: bool = False
