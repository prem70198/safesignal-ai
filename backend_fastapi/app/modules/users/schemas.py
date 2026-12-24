from typing import Optional
from pydantic import BaseModel, Field

class UserProfileUpdate(BaseModel):
    name: Optional[str] = None
    language: Optional[str] = Field(None, pattern="^(en|hi)$")

class PinUpdateRequest(BaseModel):
    current_pin: Optional[str] = None
    new_pin: str = Field(..., min_length=4, max_length=6)

class ConsentRecordRequest(BaseModel):
    type: str = Field(
        ...,
        description="Consent category: guard_mode_on_device, bystander_audio_notice, age_18_plus_eligibility, ai_feedback_clip_share, location_sharing, microphone_distress",
    )
    version: str = Field("2026-12-09.v1")
    granted: bool = Field(...)
