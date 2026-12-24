import secrets
import time
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, Optional
from fastapi import APIRouter, Header, status

from ...core.config import settings
from ...core.database import db
from ...core.exceptions import ProblemException
from ...core.redis_store import redis_store
from ...core.security import (
    decode_jwt_token,
    hash_pin,
    issue_token_pair,
    verify_staff_password,
    verify_staff_totp,
)
from ..dispatch.providers import DltSmsProvider
from .firebase_verifier import verify_firebase_id_token
from .schemas import FirebaseLoginRequest, OtpRequest, OtpVerify, StaffLoginRequest, TokenRefreshRequest, TokenResponse

router = APIRouter(prefix="/auth", tags=["Auth"])
_otp_sms_provider = DltSmsProvider()


@router.post("/otp/request")
async def request_otp(
    payload: OtpRequest,
    x_device_id: Optional[str] = Header(None, alias="X-Device-ID"),
):
    phone = payload.phone.strip()
    header_dev = x_device_id if isinstance(x_device_id, str) and x_device_id.strip() else None
    device_key = (payload.device_id or header_dev or f"phone:{phone}").strip()
    now = int(time.time())

    # 1. Check lockout (after 3 invalid verification attempts)
    if await redis_store.is_locked_out(f"otp_verify:{phone}"):
        raise ProblemException(
            status=status.HTTP_403_FORBIDDEN,
            title="Verification locked out",
            code="AUTH_OTP_LOCKED",
            detail="Account temporarily locked due to invalid OTP attempts. Try again later.",
        )

    # 2. N-10 Rate limit per phone AND per device (6th request within window refused)
    phone_ok, phone_cnt = await redis_store.check_and_increment_rate_limit(
        f"otp_phone:{phone}",
        limit=settings.OTP_RATE_LIMIT_MAX_REQUESTS,
        window_seconds=settings.OTP_RATE_WINDOW_SECONDS,
    )
    dev_ok, dev_cnt = await redis_store.check_and_increment_rate_limit(
        f"otp_dev:{device_key}",
        limit=settings.OTP_RATE_LIMIT_MAX_REQUESTS,
        window_seconds=settings.OTP_RATE_WINDOW_SECONDS,
    )
    if not phone_ok or not dev_ok:
        db.record_audit(
            actor=phone,
            action="otp_rate_limited",
            record=f"device:{device_key}",
            details={"phone_count": phone_cnt, "device_count": dev_cnt},
        )
        raise ProblemException(
            status=status.HTTP_429_TOO_MANY_REQUESTS,
            title="Too many OTP requests",
            code="AUTH_OTP_RATE_LIMITED",
            detail="OTP SMS rate limit reached for this phone or device. Wait before retrying.",
            extra={"retry_after_seconds": settings.OTP_RATE_WINDOW_SECONDS},
        )

    # 3. Generate CSPRNG 6-digit OTP (F-16: dev override ONLY when non-prod flag explicitly set)
    if settings.APP_ENV != "production" and settings.ALLOW_DEV_OTP and settings.DEV_OTP_CODE.strip():
        otp_code = settings.DEV_OTP_CODE.strip()
    else:
        otp_code = f"{secrets.randbelow(1_000_000):06d}"

    otp_entry = {
        "code": otp_code,
        "sent_at": now,
        "expires_at": now + settings.OTP_EXPIRY_SECONDS,
        "attempts": 0,
    }
    await redis_store.set_otp(phone, otp_entry, ttl_seconds=settings.OTP_EXPIRY_SECONDS)
    # Mirror in db.otp_cache strictly for single-process inspection compatibility
    db.otp_cache[phone] = otp_entry

    await _otp_sms_provider.send_sms(
        to_phone=phone,
        body=f"Your SafeSignal verification code is {otp_code}. Valid for 5 minutes.",
    )
    db.record_audit(actor=phone, action="otp_requested", record=f"device:{device_key}")

    return {
        "success": True,
        "message": f"Verification OTP dispatched to {phone} via DLT SMS channel",
        "expires_in_seconds": settings.OTP_EXPIRY_SECONDS,
    }


@router.post("/otp/verify", response_model=TokenResponse)
async def verify_otp(payload: OtpVerify):
    phone = payload.phone.strip()
    code = payload.code.strip()
    now = int(time.time())

    if await redis_store.is_locked_out(f"otp_verify:{phone}"):
        raise ProblemException(
            status=status.HTTP_403_FORBIDDEN,
            title="Verification locked out",
            code="AUTH_OTP_LOCKED",
            detail="Too many failed attempts. Try again later.",
        )

    cached = await redis_store.get_otp(phone)
    if not cached or now > int(cached.get("expires_at", 0)):
        raise ProblemException(
            status=status.HTTP_400_BAD_REQUEST,
            title="OTP expired or not requested",
            code="AUTH_OTP_EXPIRED",
            detail="The verification code has expired. Please request a new code.",
        )

    if cached["code"] != code:
        cached["attempts"] = int(cached.get("attempts", 0)) + 1
        if cached["attempts"] >= settings.OTP_MAX_ATTEMPTS:
            await redis_store.delete_otp(phone)
            db.otp_cache.pop(phone, None)
            await redis_store.set_lockout(f"otp_verify:{phone}", ttl_seconds=settings.OTP_LOCKOUT_SECONDS)
            db.record_audit(actor=phone, action="otp_locked_out", record="auth")
            raise ProblemException(
                status=status.HTTP_403_FORBIDDEN,
                title="Max attempts exceeded",
                code="AUTH_OTP_LOCKED",
                detail="Too many invalid OTP attempts. Locked out for 15 minutes.",
            )
        remaining_ttl = max(1, int(cached["expires_at"]) - now)
        await redis_store.set_otp(phone, cached, ttl_seconds=remaining_ttl)
        db.otp_cache[phone] = cached
        raise ProblemException(
            status=status.HTTP_400_BAD_REQUEST,
            title="Invalid OTP",
            code="AUTH_OTP_INVALID",
            detail="Incorrect 6-digit code. Please check and retry.",
        )

    await redis_store.delete_otp(phone)
    db.otp_cache.pop(phone, None)

    user_id = None
    for u in db.users.values():
        if u.get("phone") == phone and not u.get("deleted_at"):
            user_id = u["id"]
            break

    if not user_id:
        user_id = f"usr_{uuid.uuid4().hex[:8]}"
        db.users[user_id] = {
            "id": user_id,
            "phone": phone,
            "name": "Ananya Sharma",
            "language": "en",
            "pin_hash": hash_pin(settings.DEFAULT_SAFETY_PIN),
            "created_at": datetime.now(timezone.utc).isoformat(),
            "deleted_at": None,
            "abuse_flagged": False,
            "false_alarm_count": 0,
        }

    user = db.users[user_id]
    tokens = issue_token_pair(
        user_id=user["id"],
        phone=user.get("phone") or user.get("email") or user["id"],
        role="wearer",
    )
    db.record_audit(actor=user_id, action="login_otp_verified", record=f"user:{user_id}")

    return {
        **tokens,
        "user": {
            "id": user["id"],
            "name": user["name"],
            "phone": user["phone"],
            "email": user.get("email"),
            "language": user["language"],
            "role": "wearer",
        },
    }


@router.post("/firebase", response_model=TokenResponse)
async def firebase_login(payload: FirebaseLoginRequest):
    """Exchanges a verified Firebase Auth ID Token (Phone OTP or verified Email) for SafeSignal JWTs."""
    claims = await verify_firebase_id_token(payload.id_token, project_id=settings.FIREBASE_PROJECT_ID)
    uid = claims["sub"].strip()
    fb_phone = (claims.get("phone_number") or "").strip()
    fb_email = (claims.get("email") or "").strip().lower()
    req_phone = (payload.phone or "").strip()
    resolved_phone = fb_phone or req_phone
    resolved_name = (payload.name or claims.get("name") or "").strip()

    user_id = None
    for u in db.users.values():
        if u.get("deleted_at"):
            continue
        if u.get("firebase_uid") == uid:
            user_id = u["id"]
            break
        if fb_phone and u.get("phone") == fb_phone:
            user_id = u["id"]
            break
        if fb_email and (u.get("email") or "").strip().lower() == fb_email:
            user_id = u["id"]
            break

    if not user_id:
        user_id = f"usr_{uuid.uuid4().hex[:8]}"
        default_name = resolved_name or (fb_email.split("@")[0] if fb_email else "Ananya Sharma")
        db.users[user_id] = {
            "id": user_id,
            "phone": resolved_phone,
            "email": fb_email or None,
            "firebase_uid": uid,
            "name": default_name,
            "language": "en",
            "pin_hash": hash_pin(settings.DEFAULT_SAFETY_PIN),
            "created_at": datetime.now(timezone.utc).isoformat(),
            "deleted_at": None,
            "abuse_flagged": False,
            "false_alarm_count": 0,
        }
    else:
        user_rec = db.users[user_id]
        user_rec["firebase_uid"] = uid
        if resolved_phone and not user_rec.get("phone"):
            user_rec["phone"] = resolved_phone
        if fb_email and not user_rec.get("email"):
            user_rec["email"] = fb_email
        if resolved_name and user_rec.get("name") == "Ananya Sharma":
            user_rec["name"] = resolved_name

    user = db.users[user_id]
    db.persist_all()
    subject_contact = user.get("phone") or user.get("email") or uid
    tokens = issue_token_pair(user_id=user["id"], phone=subject_contact, role="wearer")
    db.record_audit(
        actor=user_id,
        action="login_firebase_verified",
        record=f"user:{user_id}",
        details={"firebase_uid": uid, "has_phone": bool(fb_phone), "has_email": bool(fb_email)},
    )

    return {
        **tokens,
        "user": {
            "id": user["id"],
            "name": user["name"],
            "phone": user["phone"],
            "email": user.get("email"),
            "firebase_uid": user.get("firebase_uid"),
            "language": user["language"],
            "role": "wearer",
        },
    }


@router.post("/refresh")
def refresh_token(payload: TokenRefreshRequest):
    data = decode_jwt_token(payload.refresh_token)
    if data.get("type") != "refresh":
        raise ProblemException(
            status=status.HTTP_401_UNAUTHORIZED,
            title="Invalid token type",
            code="AUTH_INVALID_TOKEN",
            detail="Refresh token required",
        )

    user_id = data.get("sub")
    user = db.users.get(user_id)
    if not user or user.get("deleted_at"):
        raise ProblemException(
            status=status.HTTP_401_UNAUTHORIZED,
            title="User no longer active",
            code="AUTH_USER_NOT_FOUND",
        )

    tokens = issue_token_pair(
        user_id=user["id"],
        phone=user.get("phone") or user.get("email") or user["id"],
        role="wearer",
    )
    db.record_audit(actor=user_id, action="token_rotated", record=f"user:{user_id}")
    return tokens


@router.post("/staff/login", response_model=TokenResponse)
def staff_login(payload: StaffLoginRequest):
    """F-16 Hardened staff auth: Argon2id password check + RFC-6238 TOTP MFA + site scoping."""
    staff_member = None
    target_email = payload.email.strip().lower()
    for s in db.staff.values():
        if s["email"].lower() == target_email:
            staff_member = s
            break

    if not staff_member or not verify_staff_password(payload.password, staff_member.get("password_hash", "")):
        db.record_audit(actor=target_email, action="staff_login_failed", record="staff_auth")
        raise ProblemException(
            status=status.HTTP_401_UNAUTHORIZED,
            title="Invalid staff credentials",
            code="STAFF_AUTH_FAILED",
        )

    if not verify_staff_totp(staff_member.get("mfa_secret", ""), payload.mfa_code):
        db.record_audit(actor=staff_member["id"], action="staff_mfa_failed", record=f"staff:{staff_member['id']}")
        raise ProblemException(
            status=status.HTTP_401_UNAUTHORIZED,
            title="Invalid or expired MFA code",
            code="STAFF_MFA_FAILED",
        )

    assigned_sites = staff_member.get("assigned_sites", [])
    tokens = issue_token_pair(
        user_id=staff_member["id"],
        phone=staff_member["email"],
        role=staff_member["role"],
        assigned_sites=assigned_sites,
    )
    db.record_audit(actor=staff_member["id"], action="staff_login", record=f"staff:{staff_member['id']}")
    return {
        **tokens,
        "user": {
            "id": staff_member["id"],
            "name": staff_member["name"],
            "email": staff_member["email"],
            "role": staff_member["role"],
            "assigned_sites": assigned_sites,
        },
    }
