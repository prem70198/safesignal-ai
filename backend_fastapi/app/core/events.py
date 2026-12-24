import asyncio
import json
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Set
from fastapi import WebSocket

from .config import settings


class EventEnvelope:
    @staticmethod
    def create(event_type: str, incident_id: str, data: Dict[str, Any]) -> Dict[str, Any]:
        return {
            "id": f"evt_{uuid.uuid4().hex[:8]}",
            "type": event_type,
            "incident_id": incident_id,
            "at": datetime.now(timezone.utc).isoformat(),
            "data": data,
        }


class EventBus:
    """
    F-14 Multi-Worker Event Bus with last_event_id replay buffer and Redis Pub/Sub fan-out.
    Distributes events across /ws/me (wearer) and /ws/staff (guard/control room)
    even when API runs across multiple server worker processes.
    """

    CHANNEL = "safesignal:ws_events"

    def __init__(self, worker_id: Optional[str] = None, redis_client: Optional[Any] = None):
        self.worker_id = worker_id or settings.WORKER_ID
        self.redis_client: Optional[Any] = redis_client
        self._pubsub_task: Optional[asyncio.Task] = None
        self._pubsub: Optional[Any] = None

        # user_id -> set of WebSockets
        self.wearer_sockets: Dict[str, Set[WebSocket]] = {}
        # site_id -> set of WebSockets
        self.staff_sockets: Dict[str, Set[WebSocket]] = {}
        # global staff sockets
        self.global_staff_sockets: Set[WebSocket] = set()
        # replay buffer
        self.event_history: List[Dict[str, Any]] = []
        self._max_history = 1000

    def bind_redis(self, redis_client: Any) -> None:
        self.redis_client = redis_client

    async def start_pubsub_listener(self) -> None:
        if self.redis_client is None:
            return
        self._pubsub = self.redis_client.pubsub()
        await self._pubsub.subscribe(self.CHANNEL)

        async def _reader() -> None:
            try:
                async for message in self._pubsub.listen():
                    if message.get("type") != "message":
                        continue
                    raw = message.get("data")
                    if isinstance(raw, bytes):
                        raw = raw.decode("utf-8")
                    if not isinstance(raw, str):
                        continue
                    packet = json.loads(raw)
                    if packet.get("origin_worker") == self.worker_id:
                        continue
                    await self._deliver_local(
                        envelope=packet["envelope"],
                        user_id=packet.get("user_id"),
                        site_id=packet.get("site_id"),
                    )
            except asyncio.CancelledError:
                pass
            except Exception:
                pass

        self._pubsub_task = asyncio.create_task(_reader())

    async def stop_pubsub_listener(self) -> None:
        if self._pubsub_task is not None:
            self._pubsub_task.cancel()
            try:
                await self._pubsub_task
            except Exception:
                pass
            self._pubsub_task = None
        if self._pubsub is not None:
            try:
                await self._pubsub.unsubscribe(self.CHANNEL)
                await self._pubsub.aclose()
            except Exception:
                pass
            self._pubsub = None

    async def connect_wearer(self, user_id: str, websocket: WebSocket, last_event_id: Optional[str] = None):
        await websocket.accept()
        if user_id not in self.wearer_sockets:
            self.wearer_sockets[user_id] = set()
        self.wearer_sockets[user_id].add(websocket)

        if last_event_id:
            await self._replay_events(websocket, last_event_id)

    def disconnect_wearer(self, user_id: str, websocket: WebSocket):
        if user_id in self.wearer_sockets:
            self.wearer_sockets[user_id].discard(websocket)
            if not self.wearer_sockets[user_id]:
                del self.wearer_sockets[user_id]

    async def connect_staff(self, site_ids: List[str], websocket: WebSocket, last_event_id: Optional[str] = None):
        await websocket.accept()
        if not site_ids:
            self.global_staff_sockets.add(websocket)
        else:
            for s_id in site_ids:
                if s_id not in self.staff_sockets:
                    self.staff_sockets[s_id] = set()
                self.staff_sockets[s_id].add(websocket)

        if last_event_id:
            await self._replay_events(websocket, last_event_id)

    def disconnect_staff(self, site_ids: List[str], websocket: WebSocket):
        self.global_staff_sockets.discard(websocket)
        for s_id in site_ids:
            if s_id in self.staff_sockets:
                self.staff_sockets[s_id].discard(websocket)

    async def _replay_events(self, websocket: WebSocket, last_event_id: str):
        found = False
        to_replay = []
        for evt in self.event_history:
            if found:
                to_replay.append(evt)
            elif evt.get("id") == last_event_id:
                found = True

        for evt in to_replay:
            try:
                await websocket.send_text(json.dumps(evt))
            except Exception:
                break

    async def _deliver_local(
        self,
        envelope: Dict[str, Any],
        user_id: Optional[str] = None,
        site_id: Optional[str] = None,
    ) -> None:
        self.event_history.append(envelope)
        if len(self.event_history) > self._max_history:
            self.event_history.pop(0)

        message_str = json.dumps(envelope)

        if user_id and user_id in self.wearer_sockets:
            dead = set()
            for ws in self.wearer_sockets[user_id]:
                try:
                    await ws.send_text(message_str)
                except Exception:
                    dead.add(ws)
            for d in dead:
                self.wearer_sockets[user_id].discard(d)

        targets = set(self.global_staff_sockets)
        if site_id and site_id in self.staff_sockets:
            targets.update(self.staff_sockets[site_id])

        dead_staff = set()
        for ws in targets:
            try:
                await ws.send_text(message_str)
            except Exception:
                dead_staff.add(ws)
        for ds in dead_staff:
            self.global_staff_sockets.discard(ds)
            if site_id and site_id in self.staff_sockets:
                self.staff_sockets[site_id].discard(ds)

    async def publish(
        self,
        event_type: str,
        incident_id: str,
        data: Dict[str, Any],
        user_id: Optional[str] = None,
        site_id: Optional[str] = None,
    ):
        envelope = EventEnvelope.create(event_type, incident_id, data)
        await self._deliver_local(envelope=envelope, user_id=user_id, site_id=site_id)

        if self.redis_client is not None:
            fanout_packet = {
                "origin_worker": self.worker_id,
                "envelope": envelope,
                "user_id": user_id,
                "site_id": site_id,
            }
            await self.redis_client.publish(self.CHANNEL, json.dumps(fanout_packet))


event_bus = EventBus()
