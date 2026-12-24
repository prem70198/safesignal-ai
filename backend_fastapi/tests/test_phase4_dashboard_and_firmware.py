from pathlib import Path
import re
import sys
import unittest

from fastapi.testclient import TestClient
import pyotp

ROOT_BACKEND = Path(__file__).resolve().parents[1]
REPO_ROOT = ROOT_BACKEND.parent
if str(ROOT_BACKEND) not in sys.path:
    sys.path.insert(0, str(ROOT_BACKEND))

from app.core.config import settings
from app.core.database import db
from app.main import app


class TestPhase4DashboardAndFirmware(unittest.TestCase):
    def test_dashboard_is_wired_to_fastapi_and_has_no_port_4000(self):
        html_path = REPO_ROOT / "responder_dashboard" / "index.html"
        html = html_path.read_text(encoding="utf-8")

        self.assertNotIn("localhost:4000", html)
        self.assertNotIn("4000", html)
        self.assertNotIn("INITIAL_STATE", html)
        self.assertNotIn("INCIDENT_ALERT", html)

        for required_marker in [
            "/v1/auth/staff/login",
            "/v1/staff/incidents",
            "/v1/staff/abuse-reviews",
            "/ws/staff",
            "incident.created",
            "location.updated",
            "incident.escalated",
            "incident.closed",
            "mapAccuracyRing",
            "detailAbusePill",
        ]:
            self.assertIn(required_marker, html)

        with TestClient(app) as client:
            resp = client.get("/dashboard")
            self.assertEqual(resp.status_code, 200)
            self.assertIn("SafeSignal Control Room", resp.text)

    def test_staff_ws_and_rest_dispatch_roundtrip(self):
        settings.ALLOW_DEV_OTP = True
        settings.DEV_OTP_CODE = "123456"
        try:
            with TestClient(app) as client:
                # 1. Authenticate staff member via Argon2 + TOTP MFA
                staff = db.staff["staff_guard_01"]
                mfa_code = pyotp.TOTP(staff["mfa_secret"]).now()
                login_res = client.post(
                    "/v1/auth/staff/login",
                    json={
                        "email": staff["email"],
                        "password": "SafeSignal@Campus#2026",
                        "mfa_code": mfa_code,
                    },
                )
                self.assertEqual(login_res.status_code, 200, msg=login_res.text)
                staff_token = login_res.json()["access_token"]

                # 2. Authenticate wearer via OTP
                phone = "+919800001122"
                client.post("/v1/auth/otp/request", json={"phone": phone})
                v_res = client.post("/v1/auth/otp/verify", json={"phone": phone, "code": "123456"})
                self.assertEqual(v_res.status_code, 200)
                wearer_token = v_res.json()["access_token"]

                # 3. Connect Guard Dashboard WebSocket + verify incident lifecycle
                with client.websocket_connect(f"/ws/staff?token={staff_token}") as ws:
                    ws.send_text("ping")
                    self.assertEqual(ws.receive_text(), "pong")

                    inc_res = client.post(
                        "/v1/incidents",
                        headers={"Authorization": f"Bearer {wearer_token}"},
                        json={
                            "client_incident_id": "p4_dash_e2e_001",
                            "trigger": "manual_sos",
                            "confirmation": "confirmed_by_user",
                            "latitude": 18.5204,
                            "longitude": 73.8567,
                            "accuracy_m": 6.5,
                            "site_id": staff["assigned_sites"][0] if staff.get("assigned_sites") else "site_campus_pune",
                        },
                    )
                    self.assertEqual(inc_res.status_code, 201, msg=inc_res.text)
                    inc_id = inc_res.json()["id"]

                    evt = ws.receive_json()
                    self.assertEqual(evt["type"], "incident.created")
                    self.assertEqual(evt["incident_id"], inc_id)

                    list_res = client.get(
                        "/v1/staff/incidents",
                        headers={"Authorization": f"Bearer {staff_token}"},
                    )
                    self.assertEqual(list_res.status_code, 200)
                    self.assertTrue(any(i["id"] == inc_id for i in list_res.json()))

                    ack_res = client.post(
                        f"/v1/staff/incidents/{inc_id}/ack",
                        headers={"Authorization": f"Bearer {staff_token}"},
                        json={"notes": "Guard unit acknowledging"},
                    )
                    self.assertEqual(ack_res.status_code, 200)

                    assign_res = client.post(
                        f"/v1/staff/incidents/{inc_id}/assign",
                        headers={"Authorization": f"Bearer {staff_token}"},
                        json={"assigned_staff_id": staff["id"], "assigned_staff_name": "Patrol Team Delta"},
                    )
                    self.assertEqual(assign_res.status_code, 200)

                    close_res = client.post(
                        f"/v1/staff/incidents/{inc_id}/close",
                        headers={"Authorization": f"Bearer {staff_token}"},
                        json={"outcome": "Wearer escorted safely"},
                    )
                    self.assertEqual(close_res.status_code, 200, msg=close_res.text)
                    self.assertEqual(close_res.json()["status"], "closed")

                    note_res = client.post(
                        f"/v1/staff/incidents/{inc_id}/notes",
                        headers={"Authorization": f"Bearer {staff_token}"},
                        json={"content": "Patrol confirmed gate entry"},
                    )
                    self.assertEqual(note_res.status_code, 200, msg=note_res.text)
        finally:
            settings.ALLOW_DEV_OTP = False
            settings.DEV_OTP_CODE = ""

    def test_locations_notes_and_heartbeat_persist_across_db_reloads(self):
        import tempfile
        from app.core.database import DatabaseStore

        with tempfile.TemporaryDirectory() as tmpdir:
            db_url = f"sqlite:///{tmpdir}/persist_check.db"
            store = DatabaseStore(database_url=db_url)
            try:
                store.incidents["inc_p"] = {
                    "id": "inc_p",
                    "user_id": "usr_p",
                    "wearer_name": "Ananya",
                    "wearer_phone": "+919900",
                    "client_incident_id": "c_p",
                    "trigger": "manual_sos",
                    "confirmation": "confirmed_by_user",
                    "status": "open",
                    "started_at": "2026-12-10T02:00:00Z",
                    "site_id": "site_campus_pune",
                    "maps_url": "https://maps.google.com/?q=18.52,73.85",
                    "guard_visible": True,
                }
                store.locations.append({
                    "incident_id": "inc_p",
                    "latitude": 18.521,
                    "longitude": 73.857,
                    "accuracy_m": 5.0,
                    "at": "2026-12-10T02:01:00Z",
                })
                store.devices["dev_p"] = {
                    "id": "dev_p",
                    "user_id": "usr_p",
                    "serial": "SS-C3-99",
                    "secret_hash": "abc",
                    "fw_version": "1.0.1",
                    "model_version": "2.1.0",
                    "battery": 77,
                    "last_seen": "2026-12-10T02:01:00Z",
                    "registered_at": "2026-12-10T01:00:00Z",
                    "status": "connected",
                }
                store.persist_all()
            finally:
                store.close()

            reloaded = DatabaseStore(database_url=db_url)
            try:
                self.assertIn("inc_p", reloaded.incidents)
                self.assertIn("inc_p", reloaded.latest_locations)
                self.assertEqual(reloaded.latest_locations["inc_p"]["latitude"], 18.521)
                self.assertEqual(reloaded.devices["dev_p"]["battery"], 77)
            finally:
                reloaded.close()

    def test_esp32c3_firmware_nimble_uuids_and_hmac_contract_parity(self):
        fw_c = (REPO_ROOT / "firmware" / "esp32_c3_badge" / "main" / "main.c").read_text(encoding="utf-8")
        fw_cmake = (REPO_ROOT / "firmware" / "esp32_c3_badge" / "main" / "CMakeLists.txt").read_text(encoding="utf-8")
        fw_sdk = (REPO_ROOT / "firmware" / "esp32_c3_badge" / "sdkconfig.defaults").read_text(encoding="utf-8")
        dart_ble = (REPO_ROOT / "mobile_app" / "lib" / "services" / "ble_badge_service.dart").read_text(encoding="utf-8")

        # 1. Verify exact 128-bit UUID strings shared across firmware and Flutter client
        uuids = [
            "4a7c8b20-5e1d-4d8a-9b34-6f20e1a0c910",
            "4a7c8b21-5e1d-4d8a-9b34-6f20e1a0c910",
            "4a7c8b22-5e1d-4d8a-9b34-6f20e1a0c910",
            "4a7c8b23-5e1d-4d8a-9b34-6f20e1a0c910",
        ]
        for u in uuids:
            self.assertIn(u, fw_c)
            self.assertIn(u, dart_ble)

        # 2. Verify little-endian NimBLE byte order for service UUID
        le_bytes = bytes.fromhex(uuids[0].replace("-", ""))[::-1]
        expected_snippet = ", ".join(f"0x{b:02x}" for b in le_bytes[:4])
        self.assertIn(expected_snippet, fw_c)

        # 3. Verify NimBLE bonding, encrypted GATT characteristics, NVS anti-replay, HMAC-SHA256 & F-06 mic fallback
        for symbol in [
            "ble_gatts_add_svcs",
            "ble_gap_security_initiate",
            "ble_hs_cfg.sm_bonding = 1",
            "ble_hs_cfg.sm_sc = 1",
            "BLE_GATT_CHR_F_READ_ENC",
            "BLE_GATT_CHR_F_WRITE_ENC",
            "mbedtls_md_hmac",
            "v1|%s|",
            "EVT_ACOUSTIC_DISTRESS",
            "ACOUSTIC",
            "nvs_set_u32",
        ]:
            self.assertIn(symbol, fw_c)

        self.assertIn("mbedtls", fw_cmake)
        self.assertIn("bt", fw_cmake)
        self.assertIn("CONFIG_BT_NIMBLE_ENABLED=y", fw_sdk)
        self.assertIn("CONFIG_BT_NIMBLE_SECURITY_ENABLE=y", fw_sdk)


if __name__ == "__main__":
    unittest.main()
