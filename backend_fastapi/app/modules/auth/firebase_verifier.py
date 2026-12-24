import re
import time
from typing import Dict, Optional, Tuple

import httpx
import jwt
from cryptography import x509

from ...core.exceptions import ProblemException

GOOGLE_CERTS_URL = (
    "https://www.googleapis.com/robot/v1/metadata/x509/"
    "securetoken@system.gserviceaccount.com"
)

_cert_cache: Dict[str, str] = {}
_cert_cache_expires_at: float = 0.0


def set_cached_firebase_certs_for_test(certs: Dict[str, str], ttl_seconds: int = 3600) -> None:
    """Injects deterministic X.509 PEM certificates for offline unit tests."""
    global _cert_cache, _cert_cache_expires_at
    _cert_cache = dict(certs)
    _cert_cache_expires_at = time.time() + max(1, ttl_seconds)


def clear_cached_firebase_certs_for_test() -> None:
    global _cert_cache, _cert_cache_expires_at
    _cert_cache = {}
    _cert_cache_expires_at = 0.0


def _parse_max_age(cache_control: str) -> int:
    match = re.search(r"max-age=(\d+)", cache_control or "")
    if match:
        return max(60, int(match.group(1)))
    return 3600


async def _fetch_google_x509_certs(force_refresh: bool = False) -> Dict[str, str]:
    global _cert_cache, _cert_cache_expires_at
    now = time.time()
    if not force_refresh and _cert_cache and now < _cert_cache_expires_at:
        return _cert_cache

    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            resp = await client.get(GOOGLE_CERTS_URL)
            resp.raise_for_status()
            certs = resp.json()
            if not isinstance(certs, dict) or not certs:
                raise ValueError("Empty Firebase certificate map")
            _cert_cache = {str(k): str(v) for k, v in certs.items()}
            ttl = _parse_max_age(resp.headers.get("Cache-Control", ""))
            _cert_cache_expires_at = now + ttl
            return _cert_cache
    except Exception as exc:
        if _cert_cache:
            return _cert_cache
        raise ProblemException(
            status=503,
            title="Firebase certificate fetch failed",
            code="AUTH_FIREBASE_UNAVAILABLE",
            detail=f"Unable to load Firebase verification certificates: {exc}",
        ) from exc


def _extract_public_key_pem(pem_str: str):
    cert = x509.load_pem_x509_certificate(pem_str.encode("utf-8"))
    return cert.public_key()


async def verify_firebase_id_token(id_token: str, *, project_id: str) -> dict:
    """
    Cryptographically verifies a Firebase Auth ID Token (RS256) against
    Google's official securetoken public certificates.
    """
    token = (id_token or "").strip()
    if not token or token.count(".") != 2:
        raise ProblemException(
            status=401,
            title="Invalid Firebase token",
            code="AUTH_FIREBASE_INVALID",
            detail="Malformed Firebase ID token.",
        )

    if not project_id:
        raise ProblemException(
            status=500,
            title="Firebase project not configured",
            code="AUTH_FIREBASE_MISCONFIGURED",
        )

    try:
        header = jwt.get_unverified_header(token)
    except jwt.PyJWTError as exc:
        raise ProblemException(
            status=401,
            title="Invalid Firebase token header",
            code="AUTH_FIREBASE_INVALID",
            detail=str(exc),
        ) from exc

    alg = header.get("alg")
    kid = header.get("kid")
    if alg != "RS256" or not isinstance(kid, str) or not kid:
        raise ProblemException(
            status=401,
            title="Unsupported Firebase token header",
            code="AUTH_FIREBASE_INVALID",
            detail="Firebase ID token must use RS256 with a valid key ID.",
        )

    certs = await _fetch_google_x509_certs(force_refresh=False)
    cert_pem: Optional[str] = certs.get(kid)
    if not cert_pem:
        certs = await _fetch_google_x509_certs(force_refresh=True)
        cert_pem = certs.get(kid)
    if not cert_pem:
        raise ProblemException(
            status=401,
            title="Unknown Firebase signing key",
            code="AUTH_FIREBASE_INVALID",
            detail="Firebase signing key ID not recognized.",
        )

    expected_issuer = f"https://securetoken.google.com/{project_id}"
    try:
        public_key = _extract_public_key_pem(cert_pem)
        claims = jwt.decode(
            token,
            public_key,
            algorithms=["RS256"],
            audience=project_id,
            issuer=expected_issuer,
            leeway=60,
            options={"require": ["exp", "iat", "sub", "aud", "iss"]},
        )
    except jwt.ExpiredSignatureError as exc:
        raise ProblemException(
            status=401,
            title="Firebase session expired",
            code="AUTH_FIREBASE_EXPIRED",
            detail="Firebase ID token has expired. Please verify again.",
        ) from exc
    except jwt.PyJWTError as exc:
        raise ProblemException(
            status=401,
            title="Firebase signature rejected",
            code="AUTH_FIREBASE_INVALID",
            detail=f"Firebase token verification failed: {exc}",
        ) from exc

    sub = claims.get("sub")
    if not isinstance(sub, str) or not sub.strip() or len(sub) > 128:
        raise ProblemException(
            status=401,
            title="Invalid Firebase subject",
            code="AUTH_FIREBASE_INVALID",
            detail="Firebase token missing valid uid subject.",
        )

    now = int(time.time())
    auth_time = claims.get("auth_time")
    if auth_time is not None and int(auth_time) > now + 60:
        raise ProblemException(
            status=401,
            title="Invalid auth_time",
            code="AUTH_FIREBASE_INVALID",
            detail="Firebase authentication time is in the future.",
        )

    # Enforce verified email when signing in by email/password without phone proof
    phone_number = (claims.get("phone_number") or "").strip()
    email = (claims.get("email") or "").strip()
    if not phone_number and not email:
        raise ProblemException(
            status=403,
            title="Verified contact required",
            code="AUTH_VERIFIED_IDENTITY_REQUIRED",
            detail="Firebase account must include a verified phone number or email address.",
        )
    if email and not phone_number and not bool(claims.get("email_verified")):
        raise ProblemException(
            status=403,
            title="Email not verified",
            code="AUTH_EMAIL_NOT_VERIFIED",
            detail="Please verify your email address via the link in your inbox before continuing.",
        )

    return claims
