from typing import Optional
from pydantic import BaseModel, Field

class StaffAckRequest(BaseModel):
    notes: Optional[str] = "Acknowledged by guard desk"

class StaffAssignRequest(BaseModel):
    assigned_staff_id: str
    assigned_staff_name: str

class StaffNoteRequest(BaseModel):
    content: str = Field(..., min_length=1)

class StaffCloseRequest(BaseModel):
    outcome: str = Field(..., min_length=2, description="e.g. Patrol dispatched, student escorted to hostel safely")
