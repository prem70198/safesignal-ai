import uuid
from dataclasses import dataclass
from typing import Dict, Optional

import httpx

from ...core.config import settings


@dataclass
class ProviderSendResult:
    success: bool
    provider_name: str
    message_id: Optional[str] = None
    error: Optional[str] = None


async def _post_with_optional_client(
    client: Optional[httpx.AsyncClient],
    url: str,
    *,
    json_body: Dict,
    headers: Dict[str, str],
) -> httpx.Response:
    if client is not None:
        return await client.post(url, json=json_body, headers=headers)
    async with httpx.AsyncClient(timeout=8.0) as owned:
        return await owned.post(url, json=json_body, headers=headers)


class DltSmsProvider:
    """F-15 Indian DLT-compliant SMS Gateway adapter (MSG91 / Kaleyra / webhook)."""

    def __init__(self, client: Optional[httpx.AsyncClient] = None):
        self.client = client

    async def send_sms(self, *, to_phone: str, body: str) -> ProviderSendResult:
        if not settings.SMS_PROVIDER_URL:
            return ProviderSendResult(
                success=True,
                provider_name="dlt_sms_dryrun",
                message_id=f"sms_{uuid.uuid4().hex[:10]}",
            )

        payload = {
            "sender": settings.SMS_SENDER_ID,
            "template_id": settings.SMS_DLT_TEMPLATE_ID,
            "mobile": to_phone,
            "message": body,
        }
        headers = {"authkey": settings.SMS_AUTH_KEY} if settings.SMS_AUTH_KEY else {}

        try:
            resp = await _post_with_optional_client(
                self.client, settings.SMS_PROVIDER_URL, json_body=payload, headers=headers
            )
            if 200 <= resp.status_code < 300:
                return ProviderSendResult(
                    success=True,
                    provider_name="dlt_sms_http",
                    message_id=f"sms_{uuid.uuid4().hex[:10]}",
                )
            return ProviderSendResult(
                success=False,
                provider_name="dlt_sms_http",
                error=f"HTTP {resp.status_code}",
            )
        except Exception as exc:
            return ProviderSendResult(success=False, provider_name="dlt_sms_http", error=str(exc))


class FcmPushProvider:
    """F-15 Firebase Cloud Messaging HTTP v1 Push Notification adapter."""

    def __init__(self, client: Optional[httpx.AsyncClient] = None):
        self.client = client

    async def send_push(
        self,
        *,
        fcm_token: str,
        title: str,
        body: str,
        data: Dict[str, str],
    ) -> ProviderSendResult:
        if not settings.FCM_PROJECT_ID or not settings.FCM_SERVER_TOKEN:
            return ProviderSendResult(
                success=True,
                provider_name="fcm_v1_dryrun",
                message_id=f"fcm_{uuid.uuid4().hex[:10]}",
            )

        url = f"https://fcm.googleapis.com/v1/projects/{settings.FCM_PROJECT_ID}/messages:send"
        payload = {
            "message": {
                "token": fcm_token,
                "notification": {"title": title, "body": body},
                "data": data,
                "android": {"priority": "HIGH"},
            }
        }
        headers = {"Authorization": f"Bearer {settings.FCM_SERVER_TOKEN}"}
        try:
            resp = await _post_with_optional_client(self.client, url, json_body=payload, headers=headers)
            if 200 <= resp.status_code < 300:
                return ProviderSendResult(
                    success=True,
                    provider_name="fcm_http_v1",
                    message_id=f"fcm_{uuid.uuid4().hex[:10]}",
                )
            return ProviderSendResult(
                success=False,
                provider_name="fcm_http_v1",
                error=f"HTTP {resp.status_code}",
            )
        except Exception as exc:
            return ProviderSendResult(success=False, provider_name="fcm_http_v1", error=str(exc))


class VoiceCallProvider:
    """F-15 Automated Voice Escalation Webhook (Exotel / Twilio compatible)."""

    def __init__(self, client: Optional[httpx.AsyncClient] = None):
        self.client = client

    async def trigger_call(self, *, to_phone: str, spoken_message: str) -> ProviderSendResult:
        if not settings.VOICE_PROVIDER_URL:
            return ProviderSendResult(
                success=True,
                provider_name="voice_dryrun",
                message_id=f"vox_{uuid.uuid4().hex[:10]}",
            )

        headers = {"Authorization": f"Bearer {settings.VOICE_AUTH_TOKEN}"} if settings.VOICE_AUTH_TOKEN else {}
        try:
            resp = await _post_with_optional_client(
                self.client,
                settings.VOICE_PROVIDER_URL,
                json_body={"to": to_phone, "message": spoken_message},
                headers=headers,
            )
            if 200 <= resp.status_code < 300:
                return ProviderSendResult(
                    success=True,
                    provider_name="voice_http",
                    message_id=f"vox_{uuid.uuid4().hex[:10]}",
                )
            return ProviderSendResult(
                success=False,
                provider_name="voice_http",
                error=f"HTTP {resp.status_code}",
            )
        except Exception as exc:
            return ProviderSendResult(success=False, provider_name="voice_http", error=str(exc))
