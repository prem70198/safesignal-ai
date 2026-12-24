import unittest
import time
import unittest
from datetime import datetime, timedelta, timezone

import jwt
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID
from fastapi.testclient import TestClient

from app.core.security import hash_pin, verify_pin, is_duress_pin, issue_token_pair, decode_jwt_token
from app.core.exceptions import ProblemException
from app.main import app
from app.modules.auth.firebase_verifier import (
    clear_cached_firebase_certs_for_test,
    set_cached_firebase_certs_for_test,
)


def _generate_test_rsa_cert(kid: str = "test_kid_1"):
    private_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    subject = issuer = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "securetoken.system.gserviceaccount.com")])
    now = datetime.now(timezone.utc)
    cert = (
        x509.CertificateBuilder()
        .subject_name(subject)
        .issuer_name(issuer)
        .public_key(private_key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - timedelta(minutes=5))
        .not_valid_after(now + timedelta(days=1))
        .sign(private_key, hashes.SHA256())
    )
    cert_pem = cert.public_bytes(serialization.Encoding.PEM).decode("utf-8")
    private_pem = private_key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    ).decode("utf-8")
    return kid, cert_pem, private_pem


class TestAuthAndSecurity(unittest.TestCase):
    def tearDown(self):
        clear_cached_firebase_certs_for_test()

    def test_pin_hashing_and_verification(self):
        pin = "1234"
        hashed = hash_pin(pin)
        self.assertTrue(hashed.startswith("$scrypt$"))
        self.assertTrue(verify_pin("1234", hashed))
        self.assertFalse(verify_pin("0000", hashed))
        self.assertFalse(verify_pin("9876", hashed))

    def test_covert_duress_pin_detection(self):
        self.assertTrue(is_duress_pin("9876"))
        self.assertFalse(is_duress_pin("1234"))
        self.assertFalse(is_duress_pin("0000"))

    def test_jwt_token_issuance_and_decoding(self):
        tokens = issue_token_pair(user_id="usr_test_123", phone="+919876543210", role="wearer")
        self.assertIn("access_token", tokens)
        self.assertIn("refresh_token", tokens)

        # Decode access token
        decoded = decode_jwt_token(tokens["access_token"])
        self.assertEqual(decoded["sub"], "usr_test_123")
        self.assertEqual(decoded["phone"], "+919876543210")
        self.assertEqual(decoded["role"], "wearer")
        self.assertEqual(decoded["type"], "access")

        # Decode refresh token
        decoded_refresh = decode_jwt_token(tokens["refresh_token"])
        self.assertEqual(decoded_refresh["sub"], "usr_test_123")
        self.assertEqual(decoded_refresh["type"], "refresh")

    def test_tampered_token_rejected(self):
        tokens = issue_token_pair(user_id="usr_test_123", phone="+919876543210")
        tampered = tokens["access_token"][:-4] + "xxxx"
        with self.assertRaises(ProblemException) as ctx:
            decode_jwt_token(tampered)
        self.assertEqual(ctx.exception.code, "AUTH_INVALID_TOKEN")

    def test_firebase_phone_and_email_login_exchange(self):
        kid, cert_pem, priv_pem = _generate_test_rsa_cert("kid_valid_1")
        set_cached_firebase_certs_for_test({kid: cert_pem})
        client = TestClient(app)

        now = int(time.time())
        phone_id_token = jwt.encode(
            {
                "iss": "https://securetoken.google.com/safesignal-5f613",
                "aud": "safesignal-5f613",
                "auth_time": now - 10,
                "user_id": "fb_uid_phone_1",
                "sub": "fb_uid_phone_1",
                "iat": now - 5,
                "exp": now + 3600,
                "phone_number": "+919876500001",
            },
            priv_pem,
            algorithm="RS256",
            headers={"kid": kid},
        )
        r_phone = client.post("/v1/auth/firebase", json={"id_token": phone_id_token})
        self.assertEqual(r_phone.status_code, 200, r_phone.text)
        body_phone = r_phone.json()
        self.assertIn("access_token", body_phone)
        self.assertEqual(body_phone["user"]["phone"], "+919876500001")
        self.assertEqual(body_phone["user"]["firebase_uid"], "fb_uid_phone_1")

        # Verified email login succeeds and supports /v1/me + /v1/auth/refresh
        email_id_token = jwt.encode(
            {
                "iss": "https://securetoken.google.com/safesignal-5f613",
                "aud": "safesignal-5f613",
                "auth_time": now - 10,
                "sub": "fb_uid_email_1",
                "iat": now - 5,
                "exp": now + 3600,
                "email": "student@campus.edu.in",
                "email_verified": True,
                "name": "Riya Verma",
            },
            priv_pem,
            algorithm="RS256",
            headers={"kid": kid},
        )
        r_email = client.post("/v1/auth/firebase", json={"id_token": email_id_token})
        self.assertEqual(r_email.status_code, 200, r_email.text)
        email_body = r_email.json()
        self.assertEqual(email_body["user"]["email"], "student@campus.edu.in")

        r_me = client.get("/v1/me", headers={"Authorization": f"Bearer {email_body['access_token']}"})
        self.assertEqual(r_me.status_code, 200)
        self.assertEqual(r_me.json()["email"], "student@campus.edu.in")

        r_ref = client.post("/v1/auth/refresh", json={"refresh_token": email_body["refresh_token"]})
        self.assertEqual(r_ref.status_code, 200)
        self.assertIn("access_token", r_ref.json())

        # Unverified email rejected with 403 AUTH_EMAIL_NOT_VERIFIED
        unverified_token = jwt.encode(
            {
                "iss": "https://securetoken.google.com/safesignal-5f613",
                "aud": "safesignal-5f613",
                "sub": "fb_uid_unverified",
                "iat": now - 5,
                "exp": now + 3600,
                "email": "pending@campus.edu.in",
                "email_verified": False,
            },
            priv_pem,
            algorithm="RS256",
            headers={"kid": kid},
        )
        r_unverified = client.post("/v1/auth/firebase", json={"id_token": unverified_token})
        self.assertEqual(r_unverified.status_code, 403)
        self.assertEqual(r_unverified.json()["code"], "AUTH_EMAIL_NOT_VERIFIED")

        # Wrong audience and expired token rejected with 401
        bad_aud = jwt.encode(
            {
                "iss": "https://securetoken.google.com/wrong-project",
                "aud": "wrong-project",
                "sub": "fb_uid_wrong",
                "iat": now - 5,
                "exp": now + 3600,
                "phone_number": "+919876500001",
            },
            priv_pem,
            algorithm="RS256",
            headers={"kid": kid},
        )
        r_bad = client.post("/v1/auth/firebase", json={"id_token": bad_aud})
        self.assertEqual(r_bad.status_code, 401)
        self.assertEqual(r_bad.json()["code"], "AUTH_FIREBASE_INVALID")

        expired_tok = jwt.encode(
            {
                "iss": "https://securetoken.google.com/safesignal-5f613",
                "aud": "safesignal-5f613",
                "sub": "fb_uid_exp",
                "iat": now - 7200,
                "exp": now - 3600,
                "phone_number": "+919876500001",
            },
            priv_pem,
            algorithm="RS256",
            headers={"kid": kid},
        )
        r_exp = client.post("/v1/auth/firebase", json={"id_token": expired_tok})
        self.assertEqual(r_exp.status_code, 401)
        self.assertEqual(r_exp.json()["code"], "AUTH_FIREBASE_EXPIRED")

        anon_tok = jwt.encode(
            {
                "iss": "https://securetoken.google.com/safesignal-5f613",
                "aud": "safesignal-5f613",
                "sub": "fb_uid_anon",
                "iat": now - 5,
                "exp": now + 3600,
            },
            priv_pem,
            algorithm="RS256",
            headers={"kid": kid},
        )
        r_anon = client.post("/v1/auth/firebase", json={"id_token": anon_tok})
        self.assertEqual(r_anon.status_code, 403)
        self.assertEqual(r_anon.json()["code"], "AUTH_VERIFIED_IDENTITY_REQUIRED")

if __name__ == "__main__":
    unittest.main()
