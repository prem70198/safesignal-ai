import asyncio
import unittest
from datetime import datetime, timedelta, timezone

from app.core.database import db
from app.core.exceptions import ProblemException
from app.modules.ai_feedback.router import record_ai_feedback, record_prompt_event, upload_feedback_clip
from app.modules.ai_feedback.schemas import AiFeedbackClipUpload, AiFeedbackCreate, AiPromptEventCreate
from app.modules.auth.router import request_otp, verify_otp
from app.modules.auth.schemas import OtpRequest, OtpVerify
from app.modules.incidents.router import create_incident, escalate_unconfirmed_incident
from app.modules.incidents.schemas import IncidentCreate
from app.modules.responders.router import check_escalation_timers, get_response_policy, list_staff_incidents
from app.modules.users.router import delete_account, get_privacy_notice, record_consent
from app.modules.users.schemas import ConsentRecordRequest


class TestPhase0Policies(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.loop = asyncio.new_event_loop()
        asyncio.set_event_loop(cls.loop)
        cls.loop.run_until_complete(request_otp(OtpRequest(phone="+919800011223")))
        code = db.otp_cache["+919800011223"]["code"]
        auth_res = cls.loop.run_until_complete(verify_otp(OtpVerify(phone="+919800011223", code=code)))
        cls.user_id = auth_res["user"]["id"]
        cls.wearer = {"sub": cls.user_id, "phone": "+919800011223", "role": "wearer"}
        cls.staff = {
            "sub": "staff_guard_01",
            "phone": "020-25601000",
            "role": "guard",
            "assigned_sites": ["site_campus_pune"],
        }

    def test_01_n02_clip_upload_strictly_requires_active_consent_and_deletes_on_revoke(self):
        notice = get_privacy_notice()
        self.assertEqual(notice["listening_mode"], "opt_in_guard_mode")
        self.assertEqual(notice["single_audio_exception"]["consent_type"], "ai_feedback_clip_share")

        pe = record_prompt_event(
            AiPromptEventCreate(
                trigger_signal="scream_panic",
                shown_at="2026-12-09T12:00:00Z",
                reply="safe",
                reply_ms=2100,
            ),
            current_user=self.wearer,
        )
        fb = record_ai_feedback(
            AiFeedbackCreate(prompt_event_id=pe["id"], false_alarm=True, notes="Hostel laugh"),
            current_user=self.wearer,
        )["feedback"]

        clip_payload = AiFeedbackClipUpload(
            explicit_user_confirm=True,
            duration_ms=3000,
            sample_rate_hz=16000,
            clip_sha256="a" * 64,
            encrypted_payload_b64="ZW5jcnlwdGVk",
        )

        # 1. Blocked before consent
        with self.assertRaises(ProblemException) as ctx:
            upload_feedback_clip(fb["id"], clip_payload, current_user=self.wearer)
        self.assertEqual(ctx.exception.code, "FEEDBACK_CLIP_CONSENT_REQUIRED")

        # 2. Succeeds when explicit opt-in consent recorded
        record_consent(ConsentRecordRequest(type="ai_feedback_clip_share", granted=True), current_user=self.wearer)
        res = upload_feedback_clip(fb["id"], clip_payload, current_user=self.wearer)
        self.assertTrue(res["success"])
        clip_id = res["clip"]["id"]
        self.assertIn(clip_id, db.ai_feedback_clips)

        # 3. Revoking consent immediately erases clip and blocks future uploads
        revoke = record_consent(
            ConsentRecordRequest(type="ai_feedback_clip_share", granted=False),
            current_user=self.wearer,
        )
        self.assertEqual(revoke["clips_deleted"], 1)
        self.assertNotIn(clip_id, db.ai_feedback_clips)

        with self.assertRaises(ProblemException) as ctx2:
            upload_feedback_clip(fb["id"], clip_payload, current_user=self.wearer)
        self.assertEqual(ctx2.exception.code, "FEEDBACK_CLIP_CONSENT_REQUIRED")

    def test_02_n04_versioned_bystander_and_adult_consents(self):
        c1 = record_consent(
            ConsentRecordRequest(type="age_18_plus_eligibility", version="2026-12-09.v1", granted=True),
            current_user=self.wearer,
        )
        c2 = record_consent(
            ConsentRecordRequest(type="bystander_audio_notice", version="2026-12-09.v1", granted=True),
            current_user=self.wearer,
        )
        self.assertEqual(c1["consent"]["version"], "2026-12-09.v1")
        self.assertEqual(c2["consent"]["type"], "bystander_audio_notice")

    def test_03_n06_and_d02_escalation_timer_and_unconfirmed_filtering(self):
        policy = get_response_policy(staff_user=self.staff)
        self.assertEqual(policy["national_emergency_phone"], "112")
        self.assertGreater(policy["ack_timeout_seconds"], 0)

        # D-02: Unconfirmed AI timeout alert stays hidden from Guard Desk until escalated
        unconf = self.loop.run_until_complete(
            create_incident(
                IncidentCreate(
                    client_incident_id="unconf_p0_001",
                    trigger="ai_prompt_no_reply",
                    confirmation="unconfirmed_no_reply",
                    latitude=18.5204,
                    longitude=73.8567,
                ),
                current_user=self.wearer,
            )
        )
        self.assertFalse(unconf["guard_visible"])
        guard_q = list_staff_incidents(staff_user=self.staff)
        self.assertFalse(any(i["id"] == unconf["id"] for i in guard_q))

        # Confirmed SOS sets ack_deadline_at and appears in guard queue
        conf = self.loop.run_until_complete(
            create_incident(
                IncidentCreate(
                    client_incident_id="conf_p0_002",
                    trigger="manual_sos",
                    confirmation="confirmed_by_user",
                    latitude=18.5204,
                    longitude=73.8567,
                ),
                current_user=self.wearer,
            )
        )
        self.assertTrue(conf["guard_visible"])
        self.assertIsNotNone(conf["ack_deadline_at"])

        # Escalation check BEFORE deadline -> does not escalate
        future_before = (datetime.now(timezone.utc) + timedelta(seconds=5)).isoformat()
        pre_chk = self.loop.run_until_complete(check_escalation_timers(as_of_iso=future_before, staff_user=self.staff))
        self.assertNotIn(conf["id"], pre_chk["escalated_ids"])

        # Escalation check AFTER deadline -> escalates & triggers 112 fallback flag
        future_after = (datetime.now(timezone.utc) + timedelta(seconds=600)).isoformat()
        post_chk = self.loop.run_until_complete(check_escalation_timers(as_of_iso=future_after, staff_user=self.staff))
        self.assertIn(conf["id"], post_chk["escalated_ids"])
        self.assertEqual(db.incidents[conf["id"]]["status"], "escalated")
        self.assertTrue(db.incidents[conf["id"]]["fallback_112_triggered"])

        # Escalating unconfirmed alert promotes it to Guard Desk
        self.loop.run_until_complete(escalate_unconfirmed_incident(unconf["id"], current_user=self.wearer))
        self.assertTrue(db.incidents[unconf["id"]]["guard_visible"])


if __name__ == "__main__":
    unittest.main()
