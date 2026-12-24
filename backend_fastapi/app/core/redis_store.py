import json
import time
from typing import Any, Dict, List, Optional, Tuple

import redis.asyncio as aioredis

from .config import settings


class SharedRedisStore:
    """
    F-14 & N-10 Shared multi-worker store for OTPs, distributed rate limits,
    and alert dispatch queues using Redis (or fakeredis in multi-worker tests).
    Falls back safely to process-local structures only when REDIS_URL is unset.
    """

    def __init__(self, redis_client: Optional[Any] = None):
        self.client: Optional[Any] = redis_client
        self._local_otp: Dict[str, Dict[str, Any]] = {}
        self._local_limits: Dict[str, List[float]] = {}
        self._local_queue: List[Dict[str, Any]] = []

    def bind_client(self, client: Any) -> None:
        self.client = client

    @classmethod
    def from_url(cls, url: str) -> "SharedRedisStore":
        client = aioredis.from_url(url, decode_responses=True)
        return cls(redis_client=client)

    async def set_otp(self, phone: str, payload: Dict[str, Any], ttl_seconds: int) -> None:
        if self.client is not None:
            await self.client.set(f"otp:{phone}", json.dumps(payload), ex=ttl_seconds)
        else:
            self._local_otp[phone] = payload

    async def get_otp(self, phone: str) -> Optional[Dict[str, Any]]:
        if self.client is not None:
            raw = await self.client.get(f"otp:{phone}")
            return json.loads(raw) if raw else None
        return self._local_otp.get(phone)

    async def delete_otp(self, phone: str) -> None:
        if self.client is not None:
            await self.client.delete(f"otp:{phone}")
        else:
            self._local_otp.pop(phone, None)

    async def set_lockout(self, key: str, ttl_seconds: int) -> None:
        if self.client is not None:
            await self.client.set(f"lock:{key}", "1", ex=ttl_seconds)
        else:
            self._local_otp[f"__lock:{key}"] = {"expires_at": int(time.time()) + ttl_seconds}

    async def is_locked_out(self, key: str) -> bool:
        if self.client is not None:
            val = await self.client.get(f"lock:{key}")
            return val is not None
        rec = self._local_otp.get(f"__lock:{key}")
        if not rec:
            return False
        if int(time.time()) > rec["expires_at"]:
            self._local_otp.pop(f"__lock:{key}", None)
            return False
        return True

    async def check_and_increment_rate_limit(
        self,
        bucket_key: str,
        limit: int,
        window_seconds: int,
    ) -> Tuple[bool, int]:
        """
        Fixed/sliding hybrid limiter returning `(allowed, current_count)`.
        N-10: Refuses the (limit + 1)th request within window cleanly.
        """
        if self.client is not None:
            key = f"rl:{bucket_key}"
            count = await self.client.incr(key)
            if count == 1:
                await self.client.expire(key, window_seconds)
            return (count <= limit), int(count)

        now = time.time()
        cutoff = now - window_seconds
        timestamps = [t for t in self._local_limits.get(bucket_key, []) if t > cutoff]
        if len(timestamps) >= limit:
            self._local_limits[bucket_key] = timestamps
            return False, len(timestamps) + 1
        timestamps.append(now)
        self._local_limits[bucket_key] = timestamps
        return True, len(timestamps)

    async def enqueue_dispatch_job(self, job: Dict[str, Any]) -> None:
        if self.client is not None:
            await self.client.lpush("safesignal:dispatch_queue", json.dumps(job))
        else:
            self._local_queue.append(job)

    async def pop_dispatch_job(self) -> Optional[Dict[str, Any]]:
        if self.client is not None:
            raw = await self.client.rpop("safesignal:dispatch_queue")
            return json.loads(raw) if raw else None
        if self._local_queue:
            return self._local_queue.pop(0)
        return None


redis_store = SharedRedisStore.from_url(settings.REDIS_URL) if settings.REDIS_URL else SharedRedisStore()
