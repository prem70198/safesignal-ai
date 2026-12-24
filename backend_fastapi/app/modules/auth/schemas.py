from typing import Optional
from pydantic import BaseModel, Field


class OtpRequest(BaseModel):
    phone: str = Field(..., description="E.164 phone number, e.g. +919876543210")
    device_id: Optional[str] = Field(None, description="Client device identifier for OTP abuse throttling (N-10)")


class OtpVerify(BaseModel):
    phone: str = Field(...)
    code: str = Field(..., min_length=4, max_length=6)


class TokenRefreshRequest(BaseModel):
    refresh_token: str


class FirebaseLoginRequest(BaseModel):
    id_token: str = Field(..., min_length=20, description="Firebase Auth ID Token (JWT) from client")
    phone: Optional[str] = Field(None, description="Optional wearer mobile number to link/store")
    name: Optional[str] = Field(None, description="Optional wearer display name")


class StaffLoginRequest(BaseModel):
    email: str
    password: str
    mfa_code: str = Field(..., min_length=6, max_length=8, description="6-digit TOTP authenticator code")


class TokenResponse(BaseModel):
    access_token: str
    refresh_token: str
    token_type: str = "bearer"
    expires_in: int
    user: dict
