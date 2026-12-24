import asyncio
from contextlib import asynccontextmanager
from pathlib import Path
import uuid
from datetime import datetime, timezone
from typing import List, Optional

from fastapi import FastAPI, Query, Request, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import HTMLResponse, JSONResponse

from .core.config import settings, validate_runtime_security
from .core.database import db
from .core.events import event_bus
from .core.exceptions import ProblemException, problem_exception_handler
from .core.redis_store import redis_store
from .core.security import decode_jwt_token
from .modules.ai_feedback.router import router as ai_router
from .modules.audit.router import router as audit_router
from .modules.auth.router import router as auth_router
from .modules.contacts.router import router as contacts_router
from .modules.devices.router import router as devices_router
from .modules.dispatch.router import router as dispatch_router
from .modules.incidents.router import router as incidents_router
from .modules.incidents.tracking_router import router as tracking_router
from .modules.responders.router import router as responders_router
from .modules.users.router import router as users_router

@asynccontextmanager
async def lifespan(_app: FastAPI):
    # F-16: Fail startup immediately if prod has dev OTP flags or missing JWT_SECRET
    validate_runtime_security(settings)
    if redis_store.client is not None:
        event_bus.bind_redis(redis_store.client)
        await event_bus.start_pubsub_listener()
    try:
        yield
    finally:
        await event_bus.stop_pubsub_listener()


app = FastAPI(
    title="SafeSignal Emergency Gateway API",
    version=settings.VERSION,
    description="FastAPI Modular Monolith for SafeSignal campus personal safety ecosystem (PostgreSQL+PostGIS, Redis Pub/Sub, DLT SMS/FCM/Voice).",
    docs_url="/docs",
    redoc_url="/redoc",
    lifespan=lifespan,
)

# CORS
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Custom RFC-7807 problem+json error handler
app.add_exception_handler(ProblemException, problem_exception_handler)

@app.middleware("http")
async def attach_request_id_header(request: Request, call_next):
    # F-16: Enforce TLS in production behind reverse proxy
    if settings.FORCE_TLS:
        proto = request.headers.get("X-Forwarded-Proto", request.url.scheme).lower()
        if proto != "https":
            return JSONResponse(
                status_code=403,
                content={"code": "TLS_REQUIRED", "title": "HTTPS/TLS transport is required in production"},
            )
    req_id = request.headers.get("X-Request-ID") or f"req_{uuid.uuid4().hex[:12]}"
    response = await call_next(request)
    response.headers["X-Request-ID"] = req_id
    if settings.FORCE_TLS:
        response.headers["Strict-Transport-Security"] = "max-age=31536000; includeSubDomains"
    return response

# Health checks
@app.get("/health", tags=["Health"])
@app.get("/v1/health", tags=["Health"])
def health_check():
    active_incidents = sum(
        1 for i in db.incidents.values()
        if i["status"] not in ["resolved", "cancelled", "closed"]
    )
    return {
        "status": "healthy",
        "system": settings.APP_NAME,
        "version": settings.VERSION,
        "active_incidents": active_incidents,
        "total_registered_users": len(db.users),
        "total_dispatches": len(db.deliveries),
        "timestamp": datetime.now(timezone.utc).isoformat(),
    }

# Mount modular routers under /v1 prefix
app.include_router(auth_router, prefix=settings.API_V1_PREFIX)
app.include_router(users_router, prefix=settings.API_V1_PREFIX)
app.include_router(contacts_router, prefix=settings.API_V1_PREFIX)
app.include_router(devices_router, prefix=settings.API_V1_PREFIX)
app.include_router(incidents_router, prefix=settings.API_V1_PREFIX)
app.include_router(responders_router, prefix=settings.API_V1_PREFIX)
app.include_router(ai_router, prefix=settings.API_V1_PREFIX)
app.include_router(audit_router, prefix=settings.API_V1_PREFIX)
app.include_router(dispatch_router, prefix=settings.API_V1_PREFIX)

# Public Tracking page (accessible under /v1/t/{token} and root /t/{token})
app.include_router(tracking_router, prefix=settings.API_V1_PREFIX)
app.include_router(tracking_router)

_DASHBOARD_PATH = Path(__file__).resolve().parents[2] / "responder_dashboard" / "index.html"


@app.get("/dashboard", response_class=HTMLResponse, tags=["Responder Dashboard"])
@app.get("/dashboard/", response_class=HTMLResponse, tags=["Responder Dashboard"])
def serve_responder_dashboard():
    """Serve the Guard & Security Responder Control Room HTML on same FastAPI origin (F-17)."""
    if not _DASHBOARD_PATH.is_file():
        return HTMLResponse(
            content="<h1>SafeSignal Responder Dashboard</h1><p>Dashboard asset not found.</p>",
            status_code=404,
        )
    return HTMLResponse(content=_DASHBOARD_PATH.read_text(encoding="utf-8"))

# --- Real-Time WebSocket Channels per Section 5 ---

@app.websocket("/ws/me")
async def websocket_wearer_endpoint(
    websocket: WebSocket,
    token: Optional[str] = Query(None),
    last_event_id: Optional[str] = Query(None),
):
    """
    WebSocket channel for the wearer's app.
    Receives: incident.updated, contact.status, staff.acknowledged.
    """
    user_id = "usr_guest"
    if token:
        try:
            payload = decode_jwt_token(token)
            user_id = payload.get("sub", user_id)
        except Exception:
            pass

    await event_bus.connect_wearer(user_id=user_id, websocket=websocket, last_event_id=last_event_id)
    try:
        while True:
            # Keepalive ping/pong
            msg = await websocket.receive_text()
            if msg == "ping":
                await websocket.send_text("pong")
    except WebSocketDisconnect:
        event_bus.disconnect_wearer(user_id=user_id, websocket=websocket)

@app.websocket("/ws/staff")
async def websocket_staff_endpoint(
    websocket: WebSocket,
    token: Optional[str] = Query(None),
    sites: Optional[str] = Query(None),
    last_event_id: Optional[str] = Query(None),
):
    """
    WebSocket channel for campus security & guard room dashboard.
    Receives: incident.created, incident.updated, location.updated, incident.acknowledged, incident.closed.
    """
    site_ids: List[str] = []
    if token:
        try:
            payload = decode_jwt_token(token)
            role = str(payload.get("role", ""))
            token_sites = payload.get("assigned_sites", [])
            if isinstance(token_sites, list) and role not in ["supervisor", "admin", "police_operator"]:
                site_ids = [str(s).strip() for s in token_sites if str(s).strip()]
        except Exception:
            await websocket.close(code=4401)
            return
    if not site_ids and sites:
        site_ids = [s.strip() for s in sites.split(",") if s.strip()]

    await event_bus.connect_staff(site_ids=site_ids, websocket=websocket, last_event_id=last_event_id)
    try:
        while True:
            msg = await websocket.receive_text()
            if msg == "ping":
                await websocket.send_text("pong")
    except WebSocketDisconnect:
        event_bus.disconnect_staff(site_ids=site_ids, websocket=websocket)
