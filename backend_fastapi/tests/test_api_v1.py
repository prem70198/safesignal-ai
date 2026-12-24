import unittest
import asyncio
from app.modules.auth.schemas import OtpRequest, OtpVerify, StaffLoginRequest
from app.modules.auth.router import request_otp, verify_otp, staff_login
from app.modules.users.schemas import ConsentRecordRequest, UserProfileUpdate
from app.modules.users.router import get_profile, update_profile, record_consent, export_user_data
from app.modules.contacts.schemas import ContactCreate
from app.modules.contacts.router import add_contact, list_contacts
from app.modules.devices.schemas import DeviceRegisterRequest, DeviceHeartbeatRequest
from app.modules.devices.router import register_device, device_heartbeat
from app.modules.incidents.schemas import IncidentCreate, LocationBatch, LocationPoint, IncidentCancelRequest, IncidentResolveRequest
from app.modules.incidents.router import create_incident, post_locations, cancel_incident, resolve_incident, get_incident_detail
from app.modules.responders.schemas import StaffAckRequest, StaffAssignRequest, StaffCloseRequest
from app.modules.responders.router import acknowledge_incident, assign_responder, close_incident
from app.modules.incidents.tracking_router import get_live_tracking_page
from app.core.database import db

class TestApiV1Direct(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.loop = asyncio.new_event_loop()
        asyncio.set_event_loop(cls.loop)

    def test_01_auth_otp_flow(self):
        # 1. Request CSPRNG OTP
        req_res = self.loop.run_until_complete(request_otp(OtpRequest(phone="+919876543210")))
        self.assertTrue(req_res["success"])
        self.assertIn("dispatched", req_res["message"])

        issued_code = db.otp_cache["+919876543210"]["code"]
        # 2. Verify OTP
        verify_res = self.loop.run_until_complete(verify_otp(OtpVerify(phone="+919876543210", code=issued_code)))
        self.assertIn("access_token", verify_res)
        self.assertEqual(verify_res["user"]["phone"], "+919876543210")

        self.__class__.user_id = verify_res["user"]["id"]
        self.__class__.wearer_user = {"sub": self.user_id, "phone": "+919876543210", "role": "wearer"}

    def test_02_profile_and_dpdp(self):
        # GET profile
        profile = get_profile(current_user=self.wearer_user)
        self.assertEqual(profile["phone"], "+919876543210")

        # Update profile
        updated = update_profile(UserProfileUpdate(name="Ananya Sharma", language="hi"), current_user=self.wearer_user)
        self.assertEqual(updated["name"], "Ananya Sharma")
        self.assertEqual(updated["language"], "hi")

        # Record consent (DPDP Act)
        cns = record_consent(ConsentRecordRequest(type="microphone_distress", version="1.0", granted=True), current_user=self.wearer_user)
        self.assertTrue(cns["success"])
        self.assertEqual(cns["consent"]["type"], "microphone_distress")

        # Export dossier (DPDP Act)
        exp = export_user_data(current_user=self.wearer_user)
        self.assertIn("user_profile", exp)
        self.assertEqual(exp["user_profile"]["name"], "Ananya Sharma")

    def test_03_contacts_flow(self):
        # Add contact
        contact = add_contact(
            ContactCreate(name="Campus Security Desk", phone="02025601000", relation="Security", is_primary=True),
            current_user=self.wearer_user,
        )
        self.assertEqual(contact["name"], "Campus Security Desk")
        self.assertTrue(contact["is_primary"])

        # List contacts
        contacts = list_contacts(current_user=self.wearer_user)
        self.assertTrue(any(c["id"] == contact["id"] for c in contacts))

    def test_04_devices_flow(self):
        device = register_device(
            DeviceRegisterRequest(serial_number="SS-BADGE-TEST-01", secret_code="SECRET_QR_XYZ_987", fw_version="1.0.0"),
            current_user=self.wearer_user,
        )
        self.assertEqual(device["serial"], "SS-BADGE-TEST-01")

        hb = device_heartbeat(
            device_id=device["id"],
            payload=DeviceHeartbeatRequest(battery_percentage=94),
            current_user=self.wearer_user,
        )
        self.assertTrue(hb["success"])
        self.assertEqual(hb["battery"], 94)

    def test_05_incident_lifecycle_and_idempotency(self):
        idem_key = "idemp_test_uuid_001"
        inc_payload = IncidentCreate(
            client_incident_id=idem_key,
            trigger="manual_sos",
            confirmation="confirmed_by_user",
            latitude=18.5204,
            longitude=73.8567,
            accuracy_m=5.0,
        )
        
        # 1. Create Incident
        inc1 = self.loop.run_until_complete(
            create_incident(payload=inc_payload, idempotency_key=idem_key, current_user=self.wearer_user)
        )
        self.assertEqual(inc1["status"], "open")
        incident_id = inc1["id"]
        tracking_token = inc1["tracking_token"]

        # 2. Idempotency verification: repeat call with same idempotency key returns exact same incident
        inc2 = self.loop.run_until_complete(
            create_incident(payload=inc_payload, idempotency_key=idem_key, current_user=self.wearer_user)
        )
        self.assertEqual(inc2["id"], incident_id)

        # 3. Batch locations
        loc_res = self.loop.run_until_complete(
            post_locations(
                incident_id=incident_id,
                payload=LocationBatch(locations=[LocationPoint(latitude=18.5208, longitude=73.8570, accuracy_m=4.0)]),
                current_user=self.wearer_user,
            )
        )
        self.assertTrue(loc_res["success"])

        # 4. Public Web Tracking Page check (/t/{token})
        html_page = get_live_tracking_page(token=tracking_token)
        self.assertEqual(html_page.status_code, 200)
        self.assertIn("SafeSignal Campus Beacon", html_page.body.decode("utf-8"))

        # 5. Staff Acknowledgment & Assignment
        staff_user = {"sub": "staff_guard_01", "phone": "020-25601000", "role": "guard"}
        ack_res = self.loop.run_until_complete(
            acknowledge_incident(incident_id=incident_id, payload=StaffAckRequest(notes="Patrol alerted"), staff_user=staff_user)
        )
        self.assertEqual(ack_res["status"], "acknowledged")

        asg_res = self.loop.run_until_complete(
            assign_responder(
                incident_id=incident_id,
                payload=StaffAssignRequest(assigned_staff_id="guard_patrol_02", assigned_staff_name="Officer Vikas K."),
                staff_user=staff_user,
            )
        )
        self.assertEqual(asg_res["status"], "assigned")

        # 6. Wearer Marks Safe (Resolve)
        res_safe = self.loop.run_until_complete(
            resolve_incident(incident_id=incident_id, payload=IncidentResolveRequest(notes="Reached hostel"), current_user=self.wearer_user)
        )
        self.assertEqual(res_safe["status"], "resolved")

        # 7. Staff Closes Incident
        close_res = self.loop.run_until_complete(
            close_incident(incident_id=incident_id, payload=StaffCloseRequest(outcome="Student safe."), staff_user=staff_user)
        )
        self.assertEqual(close_res["status"], "closed")

    def test_06_covert_duress_pin_silent_escalation(self):
        inc_payload = IncidentCreate(
            client_incident_id="idemp_duress_002",
            trigger="badge_button",
            confirmation="confirmed_by_user",
            latitude=18.5204,
            longitude=73.8567,
        )
        inc = self.loop.run_until_complete(
            create_incident(payload=inc_payload, idempotency_key="idemp_duress_002", current_user=self.wearer_user)
        )
        incident_id = inc["id"]

        # Cancel with Duress PIN "9876"
        cancel_res = self.loop.run_until_complete(
            cancel_incident(
                incident_id=incident_id,
                payload=IncidentCancelRequest(pin="9876", reason="False alarm"),
                current_user=self.wearer_user,
            )
        )
        # Client receives normal cancellation appearance
        self.assertEqual(cancel_res["status"], "cancelled")

        # But internal status was silently escalated!
        dossier = get_incident_detail(incident_id=incident_id, current_user=self.wearer_user)
        self.assertEqual(dossier["incident"]["status"], "escalated")
        self.assertEqual(dossier["incident"]["outcome"], "Forced Duress Cancellation")

if __name__ == "__main__":
    unittest.main()
