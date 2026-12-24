from typing import Optional
from pydantic import BaseModel, Field

class AiPromptEventCreate(BaseModel):
    device_id: Optional[str] = "dev_phone_local"
    model_version: str = Field("2.1.0-tflite")
    trigger_signal: str = Field(..., description="e.g. loud_acoustic_energy, sudden_impact_imu")
    shown_at: str
    reply: str = Field(..., pattern="^(safe|help|none)$")
    reply_ms: int = Field(..., description="Milliseconds between prompt appearance and user interaction")

class AiFeedbackCreate(BaseModel):
    prompt_event_id: str
    false_alarm: bool
    notes: Optional[str] = None

class AiFeedbackClipUpload(BaseModel):
    explicit_user_confirm: bool = Field(
        ...,
        description="Must be true: user explicitly confirmed sharing after feedback question (D-04).",
    )
    duration_ms: int = Field(..., ge=500, le=5000, description="Short feedback clip max 5 seconds.")
    sample_rate_hz: int = Field(16000)
    clip_sha256: str = Field(..., min_length=16)
    encrypted_payload_b64: str = Field(..., min_length=8)
