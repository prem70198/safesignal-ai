import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from ...core.config import settings
from ...core.database import db
from .providers import DltSmsProvider, FcmPushProvider, ProviderSendResult, VoiceCallProvider


class DispatchOrchestrator:
    """
    F-15 Real Alert Delivery Orchestrator:
    - Dispatches DLT SMS, FCM Push, and Voice escalation
    - Strictly enforces D-02 (`unconfirmed_no_reply` alerts personal trusted contacts only)
    - Retries failed attempts cleanly up to `DISPATCH_MAX_RETRIES` and records every attempt
      in `db.deliveries` and the incident's append-only timeline (`db.incident_events`).
    """

    def __init__(
        self,
        sms_provider: Optional[DltSmsProvider] = None,
        push_provider: Optional[FcmPushProvider] = None,
        voice_provider: Optional[VoiceCallProvider] = None,
    ):
        self.sms_provider = sms_provider or DltSmsProvider()
        self.push_provider = push_provider or FcmPushProvider()
        self.voice_provider = voice_provider or VoiceCallProvider()

    def build_incident_deliveries(self, incident: Dict[str, Any]) -> List[Dict[str, Any]]:
        user_id = incident["user_id"]
        user_name = incident.get("wearer_name", "Wearer")
        is_confirmed = incident.get("guard_visible", True)
        tracking_token = incident.get("tracking_token", "")
        maps_url = incident.get("maps_url", "")
        now_iso = datetime.now(timezone.utc).isoformat()

        user_contacts = [c for c in db.contacts.values() if c["user_id"] == user_id]
        sms_prefix = "[SAFESIGNAL EMERGENCY]" if is_confirmed else "[SAFESIGNAL UNCONFIRMED]"
        created: List[Dict[str, Any]] = []

        for c in user_contacts:
            # D-02: Never notify campus security/guards for unanswered AI prompts until confirmed
            if not is_confirmed and c.get("is_campus_security"):
                continue

            sms_text = (
                f"{sms_prefix} {user_name} may need help! "
                f"Track live: https://safesignal.campus/v1/t/{tracking_token} "
                f"Maps: {maps_url} (Campus Security: {settings.CAMPUS_SECURITY_PHONE})."
            )
            sms_delivery = {
                "id": f"del_{uuid.uuid4().hex[:8]}",
                "incident_id": incident["id"],
                "contact_id": c["id"],
                "contact_name": c["name"],
                "contact_phone": c["phone"],
                "channel": "sms",
                "provider": None,
                "status": "queued",
                "attempts": 0,
                "last_error": None,
                "provider_message_id": None,
                "message": sms_text,
                "at": now_iso,
                "updated_at": now_iso,
            }
            db.deliveries.append(sms_delivery)
            created.append(sms_delivery)

            if c.get("fcm_token"):
                push_delivery = {
                    "id": f"del_{uuid.uuid4().hex[:8]}",
                    "incident_id": incident["id"],
                    "contact_id": c["id"],
                    "contact_name": c["name"],
                    "contact_phone": c["phone"],
                    "fcm_token": c["fcm_token"],
                    "channel": "push",
                    "provider": None,
                    "status": "queued",
                    "attempts": 0,
                    "last_error": None,
                    "provider_message_id": None,
                    "message": sms_text,
                    "at": now_iso,
                    "updated_at": now_iso,
                }
                db.deliveries.append(push_delivery)
                created.append(push_delivery)

            # Voice call escalation queued ONLY for confirmed SOS primary / campus security
            if is_confirmed and (c.get("is_primary") or c.get("is_campus_security")):
                voice_delivery = {
                    "id": f"del_{uuid.uuid4().hex[:8]}",
                    "incident_id": incident["id"],
                    "contact_id": c["id"],
                    "contact_name": c["name"],
                    "contact_phone": c["phone"],
                    "channel": "voice",
                    "provider": None,
                    "status": "queued",
                    "attempts": 0,
                    "last_error": None,
                    "provider_message_id": None,
                    "message": f"SafeSignal confirmed SOS alert for {user_name}. Check SafeSignal guard dashboard immediately.",
                    "at": now_iso,
                    "updated_at": now_iso,
                }
                db.deliveries.append(voice_delivery)
                created.append(voice_delivery)

        db.persist_all()
        return created

    async def execute_delivery_with_retries(
        self,
        delivery: Dict[str, Any],
        incident: Optional[Dict[str, Any]] = None,
        max_retries: Optional[int] = None,
    ) -> Dict[str, Any]:
        retries = max_retries or settings.DISPATCH_MAX_RETRIES
        incident_id = delivery["incident_id"]
        channel = delivery["channel"]

        for attempt_num in range(1, retries + 1):
            delivery["attempts"] = int(delivery.get("attempts", 0)) + 1
            now_iso = datetime.now(timezone.utc).isoformat()
            delivery["updated_at"] = now_iso

            result: ProviderSendResult
            if channel == "sms":
                result = await self.sms_provider.send_sms(
                    to_phone=delivery["contact_phone"],
                    body=delivery["message"],
                )
            elif channel == "push":
                contact = db.contacts.get(delivery["contact_id"], {})
                token = delivery.get("fcm_token") or contact.get("fcm_token") or "dev_token"
                result = await self.push_provider.send_push(
                    fcm_token=token,
                    title="SafeSignal Emergency Alert",
                    body=delivery["message"][:160],
                    data={
                        "incident_id": incident_id,
                        "channel": "push",
                        "location_hint": (incident or {}).get("location_hint") or "Check tracking link",
                    },
                )
            else:
                result = await self.voice_provider.trigger_call(
                    to_phone=delivery["contact_phone"],
                    spoken_message=delivery["message"],
                )

            delivery["provider"] = result.provider_name
            if result.success:
                delivery["status"] = "delivered"
                delivery["provider_message_id"] = result.message_id
                delivery["last_error"] = None
                db.incident_events.append({
                    "id": f"evt_{uuid.uuid4().hex[:8]}",
                    "incident_id": incident_id,
                    "type": "delivery.delivered",
                    "actor": f"dispatch:{result.provider_name}",
                    "data": {
                        "delivery_id": delivery["id"],
                        "channel": channel,
                        "contact_name": delivery["contact_name"],
                        "attempt": delivery["attempts"],
                        "provider_message_id": result.message_id,
                    },
                    "at": now_iso,
                })
                db.persist_all()
                return delivery

            delivery["last_error"] = result.error or "provider_error"
            delivery["status"] = "retrying" if attempt_num < retries else "failed"
            db.incident_events.append({
                "id": f"evt_{uuid.uuid4().hex[:8]}",
                "incident_id": incident_id,
                "type": "delivery.retry_scheduled" if attempt_num < retries else "delivery.failed",
                "actor": f"dispatch:{result.provider_name}",
                "data": {
                    "delivery_id": delivery["id"],
                    "channel": channel,
                    "contact_name": delivery["contact_name"],
                    "attempt": delivery["attempts"],
                    "error": delivery["last_error"],
                },
                "at": now_iso,
            })

        db.persist_all()
        return delivery

    async def process_incident_deliveries(self, incident_id: str) -> List[Dict[str, Any]]:
        incident = db.incidents.get(incident_id)
        targets = [
            d for d in db.deliveries
            if d["incident_id"] == incident_id and d["status"] in ["queued", "retrying"]
        ]
        results = []
        for d in targets:
            res = await self.execute_delivery_with_retries(d, incident=incident)
            results.append(res)
        return results


dispatcher = DispatchOrchestrator()
