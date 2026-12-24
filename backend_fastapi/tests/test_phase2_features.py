import asyncio
import json
import unittest
from types import SimpleNamespace

from starlette.responses import Response
import pyotp

from app.core.database import db
from app.main import attach_request_id_header
from app.core.events import event_bus
from app.modules.auth.router import request_otp, verify_otp, staff_login
from app.modules.auth.schemas import OtpRequest, OtpVerify, StaffLoginRequest
from app.modules.devices.router import register_device
from app.modules.devices.schemas import DeviceRegisterRequest
from app.modules.incidents.router import create_incident, post_locations
from app.modules.incidents.schemas import IncidentCreate, LocationBatch, LocationPoint
from app.modules.incidents.tracking_router import get_live_tracking_page
from app.modules.responders.router import acknowledge_incident
from app.modules.responders.schemas import StaffAckRequest


class _FakeWebSocket:
    def __init__(self):
        self.accepted = False
        self.messages = []

    async def accept(self):
        self.accepted = True

    async def send_text(self, payload: str):
        self.messages.append(json.loads(payload))


class TestPhase2BackendFeatures(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        loop = asyncio.new_event_loop()
        asyncio.set_event_loop(loop)
        try:
            loop.run_until_complete(request_otp(OtpRequest(phone="+919822001122")))
            code = db.otp_cache["+919822001122"]["code"]
            wearer_tok = loop.run_until_complete(verify_otp(OtpVerify(phone="+919822001122", code=code)))
        finally:
            loop.close()
        cls.wearer_id = wearer_tok["user"]["id"]
        cls.wearer_user = {"sub": cls.wearer_id, "phone": "+919822001122", "role": "wearer"}

    def test_f10_request_id_middleware_and_idempotency(self):
        loop = asyncio.new_event_loop()
        asyncio.set_event_loop(loop)
        try:
            async def _fake_next(_req):
                return Response(content=b"ok", status_code=200)

            fake_req = SimpleNamespace(headers={"X-Request-ID": "req-phase2-test"})
            resp = loop.run_until_complete(attach_request_id_header(fake_req, _fake_next))
            self.assertEqual(resp.headers.get("X-Request-ID"), "req-phase2-test")

            fake_req_no_hdr = SimpleNamespace(headers={})
            resp2 = loop.run_until_complete(attach_request_id_header(fake_req_no_hdr, _fake_next))
            self.assertTrue(resp2.headers.get("X-Request-ID", "").startswith("req_"))

            idem_key = "phase2-idem-001"
            payload = IncidentCreate(
                client_incident_id=idem_key,
                trigger="manual_sos",
                confirmation="confirmed_by_user",
                latitude=18.5522,
                longitude=73.8262,
                accuracy_m=12.0,
            )
            inc1 = loop.run_until_complete(create_incident(payload=payload, idempotency_key=idem_key, current_user=self.wearer_user))
            inc2 = loop.run_until_complete(create_incident(payload=payload, idempotency_key=idem_key, current_user=self.wearer_user))
            self.assertEqual(inc1["id"], inc2["id"])
        finally:
            loop.close()

    def test_n07_indoor_poor_accuracy_preserves_outdoor_and_renders_hint(self):
        loop = asyncio.new_event_loop()
        asyncio.set_event_loop(loop)
        try:
            inc = loop.run_until_complete(
                create_incident(
                    payload=IncidentCreate(
                        client_incident_id="n07-idem-002",
                        trigger="manual_sos",
                        confirmation="confirmed_by_user",
                        latitude=18.5522,
                        longitude=73.8262,
                        accuracy_m=12.0,
                    ),
                    idempotency_key="n07-idem-002",
                    current_user=self.wearer_user,
                )
            )
            self.assertFalse(inc["is_indoor_low_accuracy"])
            self.assertEqual(inc["campus_zone_label"], "Hostel Block A")
            self.assertIsNotNone(inc["last_good_outdoor"])

            res = loop.run_until_complete(
                post_locations(
                    incident_id=inc["id"],
                    payload=LocationBatch(
                        locations=[
                            LocationPoint(
                                latitude=18.5508,
                                longitude=73.8295,
                                accuracy_m=125.0,
                                speed=0.0,
                            )
                        ]
                    ),
                    current_user=self.wearer_user,
                )
            )
            self.assertTrue(res["success"])
            self.assertTrue(inc["is_indoor_low_accuracy"])
            self.assertEqual(inc["location_confidence"], "low_indoor")
            self.assertIn("Last seen near Hostel Block A", inc["location_hint"])

            html = get_live_tracking_page(inc["tracking_token"]).body.decode("utf-8")
            self.assertIn("Last seen near Hostel Block A", html)
            self.assertIn("125.0", html)
        finally:
            loop.close()

    def test_f10_wearer_ws_bus_receives_staff_ack(self):
        loop = asyncio.new_event_loop()
        asyncio.set_event_loop(loop)
        ws = _FakeWebSocket()
        try:
            inc = loop.run_until_complete(
                create_incident(
                    payload=IncidentCreate(
                        client_incident_id="phase2-ws-ack-002",
                        trigger="manual_sos",
                        confirmation="confirmed_by_user",
                        latitude=18.5514,
                        longitude=73.8280,
                        accuracy_m=10.0,
                    ),
                    idempotency_key="phase2-ws-ack-002",
                    current_user=self.wearer_user,
                )
            )
            loop.run_until_complete(event_bus.connect_wearer(user_id=self.wearer_id, websocket=ws))
            totp_code = pyotp.TOTP(db.staff["staff_guard_01"]["mfa_secret"]).now()
            staff_res = staff_login(
                StaffLoginRequest(
                    email="security@campus.edu.in",
                    password="SafeSignal@Campus#2026",
                    mfa_code=totp_code,
                )
            )
            staff_user = {
                "sub": staff_res["user"]["id"],
                "phone": staff_res["user"]["email"],
                "role": staff_res["user"]["role"],
                "assigned_sites": staff_res["user"]["assigned_sites"],
            }
            loop.run_until_complete(
                acknowledge_incident(
                    incident_id=inc["id"],
                    payload=StaffAckRequest(notes="Guard patrol dispatching"),
                    staff_user=staff_user,
                )
            )
            ack_msgs = [m for m in ws.messages if m.get("type") == "staff.acknowledged"]
            self.assertEqual(len(ack_msgs), 1)
            self.assertEqual(ack_msgs[0]["incident_id"], inc["id"])
        finally:
            event_bus.disconnect_wearer(self.wearer_id, ws)
            loop.close()

    def test_f12_register_bonded_128bit_ble_badge(self):
        dev = register_device(
            DeviceRegisterRequest(
                serial_number="SS-C3-9B21",
                secret_code="BONDED-HMAC-SECRET-KEY",
                ble_address="AA:BB:CC:11:22:33",
                service_uuid="4a7c8b20-5e1d-4d8a-9b34-6f20e1a0c910",
                bonded=True,
            ),
            current_user=self.wearer_user,
        )
        self.assertEqual(dev["service_uuid"], "4a7c8b20-5e1d-4d8a-9b34-6f20e1a0c910")
        self.assertTrue(dev["bonded"])
