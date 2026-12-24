import base64
import hashlib
import hmac
import json
import secrets
import time
from typing import Any, Dict, List, Optional

from argon2 import PasswordHasher
from argon2.exceptions import VerifyMismatchError
from fastapi import Depends, Header, status
import pyotp

from .config import settings
from .database import db
from .exceptions import ProblemException

_argon2 = PasswordHasher()


# --- PIN & Staff Password Hashing (Argon2id + Scrypt) ---

def hash_pin(pin: str, salt: Optional[str] = None) -> str:
    """Hashes safety PIN using memory-hard scrypt."""
    if salt is None:
        salt = secrets.token_hex(16)

    derived = hashlib.scrypt(
        pin.encode("utf-8"),
        salt=salt.encode("utf-8"),
        n=16384,
        r=8,
        p=1,
        maxmem=32 * 1024 * 1024,
        dklen=32,
    )
    return f"$scrypt$n=16384,r=8,p=1${salt}${derived.hex()}"


def verify_pin(pin: str, hashed: str) -> bool:
    """Verifies a PIN against stored hash in constant time."""
    try:
        parts = hashed.split("$")
        if len(parts) >= 5 and parts[1] == "scrypt":
            salt = parts[3]
            expected_hex = parts[4]
            test_hash = hash_pin(pin, salt=salt)
            test_parts = test_hash.split("$")
            return hmac.compare_digest(expected_hex, test_parts[4])
        return hmac.compare_digest(pin, hashed)
    except Exception:
        return False


def is_duress_pin(pin: str) -> bool:
    """Checks if the entered PIN matches the silent covert duress PIN."""
    return hmac.compare_digest(pin, settings.COVERT_DURESS_PIN)


def hash_staff_password(password: str) -> str:
    """F-16: Hashes staff password with Argon2id."""
    return _argon2.hash(password)


def verify_staff_password(password: str, password_hash: str) -> bool:
    """F-16: Verifies Argon2id staff password hash in constant time."""
    try:
        return bool(_argon2.verify(password_hash, password))
    except VerifyMismatchError:
        return False
    except Exception:
        return False


def verify_staff_totp(mfa_secret: str, code: Optional[str]) -> bool:
    """F-16: Verifies RFC-6238 TOTP 2FA code via pyotp."""
    if not code or not code.strip():
        return False
    try:
        return bool(pyotp.TOTP(mfa_secret).verify(code.strip(), valid_window=1))
    except Exception:
        return False


# --- JWT Engine with Key Rotation (F-16) ---

def _b64encode(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).decode("utf-8").rstrip("=")


def _b64decode(s: str) -> bytes:
    padding = "=" * ((4 - len(s) % 4) % 4)
    return base64.urlsafe_b64decode(s + padding)


def create_jwt_token(payload: Dict[str, Any], expires_seconds: int) -> str:
    """Creates an HMAC-SHA256 JWT token signed with the active key ID (`kid`)."""
    header = {"alg": "HS256", "typ": "JWT", "kid": settings.JWT_KEY_ID}
    body = dict(payload)
    now = int(time.time())
    body["iat"] = now
    body["exp"] = now + expires_seconds

    h_b64 = _b64encode(json.dumps(header, separators=(",", ":")).encode("utf-8"))
    p_b64 = _b64encode(json.dumps(body, separators=(",", ":")).encode("utf-8"))

    signing_input = f"{h_b64}.{p_b64}".encode("utf-8")
    sig = hmac.new(settings.JWT_SECRET.encode("utf-8"), signing_input, hashlib.sha256).digest()
    s_b64 = _b64encode(sig)

    return f"{h_b64}.{p_b64}.{s_b64}"


def decode_jwt_token(token: str) -> Dict[str, Any]:
    """
    Validates JWT token against active secret + rotated previous secrets
    (`JWT_PREVIOUS_SECRETS`) so key rotation does not drop live sessions.
    """
    parts = token.split(".")
    if len(parts) != 3:
        raise ProblemException(
            status=401,
            title="Invalid token structure",
            code="AUTH_INVALID_TOKEN",
        )

    h_b64, p_b64, s_b64 = parts
    signing_input = f"{h_b64}.{p_b64}".encode("utf-8")

    try:
        provided_sig = _b64decode(s_b64)
    except Exception:
        raise ProblemException(status=401, title="Invalid signature encoding", code="AUTH_INVALID_TOKEN")

    candidate_secrets: List[str] = [settings.JWT_SECRET, *settings.JWT_PREVIOUS_SECRETS]
    matched = False
    for sec in candidate_secrets:
        if not sec:
            continue
        expected_sig = hmac.new(sec.encode("utf-8"), signing_input, hashlib.sha256).digest()
        if hmac.compare_digest(expected_sig, provided_sig):
            matched = True
            break

    if not matched:
        raise ProblemException(status=401, title="Token signature mismatch", code="AUTH_INVALID_TOKEN")

    try:
        payload = json.loads(_b64decode(p_b64).decode("utf-8"))
    except Exception:
        raise ProblemException(status=401, title="Invalid payload json", code="AUTH_INVALID_TOKEN")

    if "exp" in payload and payload["exp"] < int(time.time()):
        raise ProblemException(status=401, title="Token has expired", code="AUTH_TOKEN_EXPIRED")

    return payload


def issue_token_pair(
    user_id: str,
    phone: str,
    role: str = "wearer",
    assigned_sites: Optional[List[str]] = None,
) -> Dict[str, Any]:
    """Generates short-lived access token (15m) and rotating refresh token (30d)."""
    access_claims: Dict[str, Any] = {
        "sub": user_id,
        "phone": phone,
        "role": role,
        "type": "access",
    }
    if assigned_sites is not None:
        access_claims["assigned_sites"] = list(assigned_sites)

    access_token = create_jwt_token(
        access_claims,
        expires_seconds=settings.ACCESS_TOKEN_EXPIRE_MINUTES * 60,
    )
    refresh_token = create_jwt_token(
        {"sub": user_id, "type": "refresh", "jti": secrets.token_hex(8)},
        expires_seconds=settings.REFRESH_TOKEN_EXPIRE_DAYS * 86400,
    )
    return {
        "access_token": access_token,
        "refresh_token": refresh_token,
        "token_type": "bearer",
        "expires_in": settings.ACCESS_TOKEN_EXPIRE_MINUTES * 60,
    }


# --- FastAPI Authentication & Site-Scoping Dependencies ---

def get_current_user(authorization: Optional[str] = Header(None)) -> Dict[str, Any]:
    if not authorization or not authorization.startswith("Bearer "):
        raise ProblemException(
            status=status.HTTP_401_UNAUTHORIZED,
            title="Authorization header missing or invalid",
            code="AUTH_UNAUTHORIZED",
            detail="Valid Bearer <access_token> required in Authorization header",
        )
    token = authorization.split(" ")[1]
    payload = decode_jwt_token(token)
    if payload.get("type") != "access":
        raise ProblemException(
            status=status.HTTP_401_UNAUTHORIZED,
            title="Invalid token type",
            code="AUTH_INVALID_TOKEN",
            detail="Refresh tokens cannot be used to authenticate API requests",
        )
    return payload


def get_current_staff_user(user: Dict[str, Any] = Depends(get_current_user)) -> Dict[str, Any]:
    if user.get("role") not in ["guard", "supervisor", "police_operator", "admin"]:
        raise ProblemException(
            status=status.HTTP_403_FORBIDDEN,
            title="Access forbidden",
            code="STAFF_FORBIDDEN",
            detail="Staff credentials with appropriate role required",
        )
    return user


def assert_staff_site_access(staff_user: Dict[str, Any], target_site_id: Optional[str]) -> None:
    """
    F-16: Enforces role & site scoping on incident detail, ack, assign, note, and close.
    A guard cannot read or operate on another site's incidents.
    """
    role = staff_user.get("role", "")
    if role in ["supervisor", "police_operator", "admin"]:
        return

    assigned_sites = staff_user.get("assigned_sites")
    if assigned_sites is None:
        staff_rec = db.staff.get(staff_user.get("sub", ""))
        assigned_sites = staff_rec.get("assigned_sites", []) if staff_rec else []

    if not target_site_id or target_site_id not in assigned_sites:
        raise ProblemException(
            status=status.HTTP_403_FORBIDDEN,
            title="Access denied for external site",
            code="STAFF_SITE_FORBIDDEN",
            detail=f"Guard credentials are restricted from accessing site '{target_site_id}'.",
        )
