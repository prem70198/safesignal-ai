import asyncio
import json
import os
import tempfile
import unittest
from types import SimpleNamespace

import fakeredis
import fakeredis.aioredis
import httpx
import pyotp

from app.core.config import Settings, settings, validate_runtime_security
from app.core.database import DatabaseStore, db
from app.core.events import EventBus
from app.core.exceptions import ProblemException
from app.core.redis_store import SharedRedisStore
from app.core.security import create_jwt_token, decode_jwt_token
from app.main import attach_request_id_header
from app.modules.auth.router import request_otp, staff_login, verify_otp
from app.modules.auth.schemas import OtpRequest, OtpVerify, StaffLoginRequest
from app.modules.dispatch.providers import DltSmsProvider, FcmPushProvider, VoiceCallProvider
from app.modules.dispatch.service import DispatchOrchestrator
from app.modules.incidents.router import cancel_incident, create_incident
from app.modules.incidents.schemas import IncidentCancelRequest, IncidentCreate
from app.modules.responders.router import acknowledge_incident, get_incident_dossier, list_abuse_reviews
from app.modules.responders.schemas import StaffAckRequest
from scripts.backup_and_restore_drill import run_sqlite_backup_and_restore_drill
from starlette.responses import Response


class _WsCollector:
    def __init__(self):
        self.messages = []

    async def accept(self):
        return None

    async def send_text(self, text: str):
        self.messages.append(json.loads(text))


class TestPhase3Tickets(unittest.TestCase):
    def test_f13_server_restart_persistence_and_backup_restore_drill(self):
        with tempfile.TemporaryDirectory() as tmp:
            db_path = os.path.join(tmp, "phase3_persist.db")
            db_url = f"sqlite+aiosqlite:///{db_path}"

            # Server boot 1: insert user, active incident, and audit record
            store1 = DatabaseStore(database_url=db_url)
            store1.users["usr_p3"] = {
                "id": "usr_p3",
                "phone": "+919900112233",
                "name": "Meera Joshi",
                "language": "en",
                "pin_hash": "hash123",
                "created_at": "2026-12-10T01:00:00Z",
                "deleted_at": None,
                "abuse_flagged": False,
                "false_alarm_count": 0,
            }
            store1.incidents["inc_p3_live"] = {
                "id": "inc_p3_live",
                "user_id": "usr_p3",
                "wearer_name": "Meera Joshi",
                "wearer_phone": "+919900112233",
                "client_incident_id": "idem_p3_01",
                "trigger": "manual_sos",
                "confirmation": "confirmed_by_user",
                "status": "open",
                "started_at": "2026-12-10T01:05:00Z",
                "site_id": "site_campus_pune",
                "maps_url": "https://maps.google.com/?q=18.55,73.82",
            }
            store1.record_audit(actor="usr_p3", action="sos_incident_created", record="incident:inc_p3_live")
            store1.close()

            # Server boot 2 (simulated restart): hydrate from disk DB
            store2 = DatabaseStore(database_url=db_url)
            self.assertIn("usr_p3", store2.users)
            self.assertIn("inc_p3_live", store2.incidents)
            self.assertEqual(store2.incidents["inc_p3_live"]["wearer_name"], "Meera Joshi")
            self.assertTrue(any(a["record"] == "incident:inc_p3_live" for a in store2.audit_log))
            store2.close()

            # Timed backup & restore drill
            drill = run_sqlite_backup_and_restore_drill(db_path, os.path.join(tmp, "backups"))
            self.assertEqual(drill["status"], "PASSED")
            self.assertEqual(drill["source_counts"]["incidents"], 1)
            self.assertEqual(drill["restored_counts"]["incidents"], 1)
            self.assertGreaterEqual(drill["elapsed_ms"], 0.0)

    def test_f14_multi_worker_redis_pubsub_and_shared_otp_store(self):
        async def _run():
            server = fakeredis.FakeServer()
            r1 = fakeredis.aioredis.FakeRedis(server=server, decode_responses=True)
            r2 = fakeredis.aioredis.FakeRedis(server=server, decode_responses=True)

            # Shared OTP store across two workers
            redis_w1 = SharedRedisStore(r1)
            redis_w2 = SharedRedisStore(r2)
            await redis_w1.set_otp("+919811122233", {"code": "654321", "attempts": 0}, ttl_seconds=300)
            fetched = await redis_w2.get_otp("+919811122233")
            self.assertEqual(fetched["code"], "654321")

            # Two independent worker event buses sharing Redis Pub/Sub
            bus_worker_1 = EventBus(worker_id="worker-A", redis_client=r1)
            bus_worker_2 = EventBus(worker_id="worker-B", redis_client=r2)
            await bus_worker_2.start_pubsub_listener()

            dashboard_ws_on_w2 = _WsCollector()
            await bus_worker_2.connect_staff(site_ids=["site_campus_pune"], websocket=dashboard_ws_on_w2)

            await bus_worker_1.publish(
                event_type="incident.created",
                incident_id="inc_multi_01",
                data={"incident_id": "inc_multi_01", "wearer_name": "Priya"},
                site_id="site_campus_pune",
            )
            await asyncio.sleep(0.1)

            await bus_worker_2.stop_pubsub_listener()
            await r1.aclose()
            await r2.aclose()
            self.assertTrue(any(m.get("incident_id") == "inc_multi_01" for m in dashboard_ws_on_w2.messages))

        asyncio.run(_run())

    def test_f15_real_sms_push_voice_dispatch_with_retries_and_d02(self):
        old_sms_url = settings.SMS_PROVIDER_URL
        old_fcm_id = settings.FCM_PROJECT_ID
        old_fcm_tok = settings.FCM_SERVER_TOKEN
        old_vox_url = settings.VOICE_PROVIDER_URL
        settings.SMS_PROVIDER_URL = "https://sms.example.test/send"
        settings.FCM_PROJECT_ID = "safesignal-test"
        settings.FCM_SERVER_TOKEN = "fcm-tok"
        settings.VOICE_PROVIDER_URL = "https://voice.example.test/call"

        sms_attempts = {"n": 0}

        def sms_handler(_request: httpx.Request) -> httpx.Response:
            sms_attempts["n"] += 1
            if sms_attempts["n"] < 3:
                return httpx.Response(503, json={"error": "upstream busy"})
            return httpx.Response(200, json={"id": "msg_ok"})

        ok_handler = lambda _req: httpx.Response(200, json={"ok": True})

        async def _run():
            # Reset user contacts for clean test
            db.users["usr_f15"] = {
                "id": "usr_f15", "phone": "+919911002200", "name": "Kavya", "language": "en",
                "pin_hash": "h", "created_at": "2026-12-10T00:00:00Z", "deleted_at": None,
                "abuse_flagged": False, "false_alarm_count": 0,
            }
            db.contacts["cnt_mom_f15"] = {
                "id": "cnt_mom_f15", "user_id": "usr_f15", "name": "Mom", "phone": "+919900011122",
                "relation": "Mother", "is_primary": True, "is_campus_security": False, "fcm_token": "tok_mom_1",
            }
            db.contacts["cnt_guard_f15"] = {
                "id": "cnt_guard_f15", "user_id": "usr_f15", "name": "Guard", "phone": "02025601000",
                "relation": "Security", "is_primary": False, "is_campus_security": True, "fcm_token": None,
            }

            orch = DispatchOrchestrator(
                sms_provider=DltSmsProvider(client=httpx.AsyncClient(transport=httpx.MockTransport(sms_handler))),
                push_provider=FcmPushProvider(client=httpx.AsyncClient(transport=httpx.MockTransport(ok_handler))),
                voice_provider=VoiceCallProvider(client=httpx.AsyncClient(transport=httpx.MockTransport(ok_handler))),
            )

            confirmed_inc = {
                "id": "inc_f15_conf", "user_id": "usr_f15", "wearer_name": "Kavya",
                "guard_visible": True, "tracking_token": "trk_1", "maps_url": "https://maps.google.com/?q=18.5,73.8",
                "location_hint": "Hostel Block A",
            }
            db.incidents["inc_f15_conf"] = confirmed_inc
            created = orch.build_incident_deliveries(confirmed_inc)
            channels = {d["channel"] for d in created}
            self.assertEqual(channels, {"sms", "push", "voice"})

            processed = await orch.process_incident_deliveries("inc_f15_conf")
            mom_sms = next(d for d in processed if d["channel"] == "sms" and d["contact_id"] == "cnt_mom_f15")
            self.assertEqual(mom_sms["status"], "delivered")
            self.assertEqual(mom_sms["attempts"], 3)
            self.assertTrue(
                any(
                    e["incident_id"] == "inc_f15_conf" and e["type"] == "delivery.retry_scheduled"
                    for e in db.incident_events
                )
            )

            # D-02 Unconfirmed AI alert must skip guard & voice channels
            unconf_inc = {
                "id": "inc_f15_unconf", "user_id": "usr_f15", "wearer_name": "Kavya",
                "guard_visible": False, "tracking_token": "trk_2", "maps_url": "https://maps.google.com/?q=18.5,73.8",
            }
            unconf_deliveries = orch.build_incident_deliveries(unconf_inc)
            self.assertTrue(all(d["contact_id"] != "cnt_guard_f15" for d in unconf_deliveries))
            self.assertTrue(all(d["channel"] != "voice" for d in unconf_deliveries))

        try:
            asyncio.run(_run())
        finally:
            settings.SMS_PROVIDER_URL = old_sms_url
            settings.FCM_PROJECT_ID = old_fcm_id
            settings.FCM_SERVER_TOKEN = old_fcm_tok
            settings.VOICE_PROVIDER_URL = old_vox_url

    def test_f16_hardened_secrets_csprng_otp_argon2_mfa_and_site_scoping(self):
        # 1. Verify no static secret or hardcoded dev OTP in backend_fastapi/app
        app_root = os.path.join(os.path.dirname(os.path.dirname(__file__)), "app")
        for root, _, files in os.walk(app_root):
            for fn in files:
                if fn.endswith(".py"):
                    with open(os.path.join(root, fn), "r", encoding="utf-8") as fh:
                        content = fh.read()
                    self.assertNotIn("safesignal-campus-dev-secret", content, msg=fn)
                    self.assertNotIn("123456", content, msg=fn)

        # 2. Production startup gate refuses dev OTP and weak/missing env secrets
        with self.assertRaises(RuntimeError):
            validate_runtime_security(Settings(APP_ENV="production", ALLOW_DEV_OTP=True))
        with self.assertRaises(RuntimeError):
            validate_runtime_security(Settings(APP_ENV="production", ALLOW_DEV_OTP=False, DATABASE_URL="postgresql+asyncpg://u:p@h/db"))

        # 3. Fixed "123456" OTP fails verification against CSPRNG OTP
        loop = asyncio.new_event_loop()
        asyncio.set_event_loop(loop)
        try:
            loop.run_until_complete(request_otp(OtpRequest(phone="+919700112233")))
            with self.assertRaises(ProblemException):
                loop.run_until_complete(verify_otp(OtpVerify(phone="+919700112233", code="123456")))

            # 4. JWT key rotation works cleanly
            old_active = settings.JWT_SECRET
            old_prev = list(settings.JWT_PREVIOUS_SECRETS)
            try:
                settings.JWT_SECRET = "rotated-key-alpha-32-bytes-minimum-len"
                tok = create_jwt_token({"sub": "usr_rot", "type": "access"}, 60)
                settings.JWT_PREVIOUS_SECRETS = [settings.JWT_SECRET]
                settings.JWT_SECRET = "rotated-key-beta-32-bytes-minimum-len!"
                decoded = decode_jwt_token(tok)
                self.assertEqual(decoded["sub"], "usr_rot")
            finally:
                settings.JWT_SECRET = old_active
                settings.JWT_PREVIOUS_SECRETS = old_prev

            # 5. Argon2 + TOTP MFA Staff login
            wrong_pw = StaffLoginRequest(email="security@campus.edu.in", password="wrong", mfa_code="000000")
            with self.assertRaises(ProblemException) as pw_err:
                staff_login(wrong_pw)
            self.assertEqual(pw_err.exception.code, "STAFF_AUTH_FAILED")

            wrong_mfa = StaffLoginRequest(email="security@campus.edu.in", password="SafeSignal@Campus#2026", mfa_code="000000")
            with self.assertRaises(ProblemException) as mfa_err:
                staff_login(wrong_mfa)
            self.assertEqual(mfa_err.exception.code, "STAFF_MFA_FAILED")

            good_code = pyotp.TOTP(db.staff["staff_guard_01"]["mfa_secret"]).now()
            staff_tok = staff_login(
                StaffLoginRequest(
                    email="security@campus.edu.in",
                    password="SafeSignal@Campus#2026",
                    mfa_code=good_code,
                )
            )
            self.assertEqual(staff_tok["user"]["assigned_sites"], ["site_campus_pune"])

            # 6. Cross-site isolation: site_campus_pune guard cannot read/ack site_hostel_north incident
            db.incidents["inc_north_only"] = {
                "id": "inc_north_only", "user_id": "usr_p3", "wearer_name": "Riya", "wearer_phone": "+9199",
                "client_incident_id": "idemp_north", "trigger": "manual_sos", "confirmation": "confirmed_by_user",
                "status": "open", "started_at": "2026-12-10T01:00:00Z", "site_id": "site_hostel_north",
                "maps_url": "https://maps.google.com/?q=18.56,73.82", "guard_visible": True,
            }
            pune_guard = {
                "sub": "staff_guard_01", "role": "guard", "assigned_sites": ["site_campus_pune"],
            }
            with self.assertRaises(ProblemException) as site_err:
                get_incident_dossier("inc_north_only", staff_user=pune_guard)
            self.assertEqual(site_err.exception.code, "STAFF_SITE_FORBIDDEN")

            with self.assertRaises(ProblemException) as ack_err:
                loop.run_until_complete(
                    acknowledge_incident("inc_north_only", StaffAckRequest(notes="nope"), staff_user=pune_guard)
                )
            self.assertEqual(ack_err.exception.code, "STAFF_SITE_FORBIDDEN")

            # 7. TLS middleware check
            old_tls = settings.FORCE_TLS
            settings.FORCE_TLS = True
            try:
                async def _ok(_req):
                    return Response(content=b"ok", status_code=200)
                http_req = SimpleNamespace(headers={}, url=SimpleNamespace(scheme="http"))
                res_http = loop.run_until_complete(attach_request_id_header(http_req, _ok))
                self.assertEqual(res_http.status_code, 403)
                https_req = SimpleNamespace(headers={"X-Forwarded-Proto": "https"}, url=SimpleNamespace(scheme="http"))
                res_https = loop.run_until_complete(attach_request_id_header(https_req, _ok))
                self.assertEqual(res_https.status_code, 200)
            finally:
                settings.FORCE_TLS = old_tls
        finally:
            loop.close()

    def test_n10_otp_rate_limit_6th_refused_and_repeat_false_alarm_flagged(self):
        loop = asyncio.new_event_loop()
        asyncio.set_event_loop(loop)
        try:
            # 1. N-10 OTP throttling: 5 succeed on device, 6th request in window fails with 429
            dev_id = "dev_otp_flood_test_1"
            for i in range(5):
                res = loop.run_until_complete(
                    request_otp(OtpRequest(phone=f"+91960000000{i}", device_id=dev_id))
                )
                self.assertTrue(res["success"])

            with self.assertRaises(ProblemException) as otp_6th:
                loop.run_until_complete(
                    request_otp(OtpRequest(phone="+919600000009", device_id=dev_id))
                )
            self.assertEqual(otp_6th.exception.status, 429)
            self.assertEqual(otp_6th.exception.code, "AUTH_OTP_RATE_LIMITED")

            # 2. N-10 Prank alerts limit & repeat false-alarm account flagging
            loop.run_until_complete(request_otp(OtpRequest(phone="+919500112233", device_id="dev_clean_n10")))
            code = db.otp_cache["+919500112233"]["code"]
            tok = loop.run_until_complete(verify_otp(OtpVerify(phone="+919500112233", code=code)))
            uid = tok["user"]["id"]
            wearer = {"sub": uid, "phone": "+919500112233", "role": "wearer"}

            for idx in range(5):
                inc = loop.run_until_complete(
                    create_incident(
                        IncidentCreate(
                            client_incident_id=f"prank_idem_{idx}",
                            trigger="manual_sos",
                            confirmation="confirmed_by_user",
                            latitude=18.55,
                            longitude=73.82,
                        ),
                        idempotency_key=f"prank_idem_{idx}",
                        current_user=wearer,
                    )
                )
                if idx < 3:
                    loop.run_until_complete(
                        cancel_incident(
                            inc["id"],
                            IncidentCancelRequest(pin="1234", reason="False prank"),
                            current_user=wearer,
                        )
                    )

            # 6th incident in 1 hour rejected with 429
            with self.assertRaises(ProblemException) as inc_6th:
                loop.run_until_complete(
                    create_incident(
                        IncidentCreate(
                            client_incident_id="prank_idem_5",
                            trigger="manual_sos",
                            confirmation="confirmed_by_user",
                            latitude=18.55,
                            longitude=73.82,
                        ),
                        idempotency_key="prank_idem_5",
                        current_user=wearer,
                    )
                )
            self.assertEqual(inc_6th.exception.status, 429)
            self.assertEqual(inc_6th.exception.code, "INCIDENT_RATE_LIMITED")

            # Account flagged & visible in human abuse review queue
            self.assertTrue(db.users[uid]["abuse_flagged"])
            reviews = list_abuse_reviews(staff_user={"sub": "staff_supervisor_01", "role": "supervisor"})
            self.assertTrue(any(r["user_id"] == uid and r["status"] == "pending_review" for r in reviews))
        finally:
            loop.close()
