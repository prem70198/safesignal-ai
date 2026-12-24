from typing import Optional
from pydantic import BaseModel, Field

class ContactCreate(BaseModel):
    name: str = Field(..., min_length=2)
    phone: str = Field(..., min_length=10)
    relation: str = Field("Friend", description="Mother, Father, Campus Security, Roommate, etc.")
    is_primary: bool = Field(False)
    is_campus_security: bool = Field(False)
    fcm_token: Optional[str] = None

class ContactUpdate(BaseModel):
    name: Optional[str] = None
    phone: Optional[str] = None
    relation: Optional[str] = None
    is_primary: Optional[bool] = None
    is_campus_security: Optional[bool] = None
    fcm_token: Optional[str] = None

class ContactInviteResponse(BaseModel):
    accepted: bool
