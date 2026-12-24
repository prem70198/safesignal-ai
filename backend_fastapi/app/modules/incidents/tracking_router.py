import os
from fastapi import APIRouter, HTTPException
from fastapi.responses import HTMLResponse

from ...core.database import db

router = APIRouter(tags=["Public Live Tracking"])

TEMPLATE_PATH = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(__file__))), "templates", "tracking.html")

@router.get("/t/{token}", response_class=HTMLResponse)
def get_live_tracking_page(token: str):
    token_record = db.public_tokens.get(token)
    if not token_record:
        return HTMLResponse(
            status_code=404,
            content="""
            <!DOCTYPE html>
            <html>
            <head><title>SafeSignal - Session Expired</title><meta name="viewport" content="width=device-width, initial-scale=1.0"></head>
            <body style="background:#0A0F1D;color:#FFF;font-family:sans-serif;padding:30px;text-align:center;">
              <h2 style="color:#F59E0B;">Tracking Link Expired</h2>
              <p style="color:#94A3B8;margin-top:12px;">This emergency tracking session has concluded or the secure link has expired.</p>
              <div style="margin-top:24px;">
                <a href="tel:112" style="background:#DC2626;color:#FFF;padding:12px 24px;border-radius:8px;text-decoration:none;font-weight:bold;">Call Police 112</a>
              </div>
            </body>
            </html>
            """,
        )

    incident_id = token_record["incident_id"]
    incident = db.incidents.get(incident_id)
    if not incident:
        raise HTTPException(status_code=404, detail="Incident not found")

    latest_loc = incident.get("latest_location") or {"latitude": 18.5204, "longitude": 73.8567, "accuracy_m": 8.0, "at": "Now"}

    with open(TEMPLATE_PATH, "r", encoding="utf-8") as f:
        html = f.read()

    # Simple, robust templating without external dependency
    html = html.replace("{{WEARER_NAME}}", str(incident.get("wearer_name", "SafeSignal User")))
    html = html.replace("{{LATITUDE}}", str(latest_loc.get("latitude", 18.5204)))
    html = html.replace("{{LONGITUDE}}", str(latest_loc.get("longitude", 73.8567)))
    html = html.replace("{{ACCURACY}}", str(latest_loc.get("accuracy_m", 8.0)))
    html = html.replace("{{TIMESTAMP}}", str(latest_loc.get("at", "Active")))
    html = html.replace(
        "{{LOCATION_HINT}}",
        str(incident.get("location_hint") or latest_loc.get("location_hint") or "Live outdoor GPS fix"),
    )
    
    # If incident is resolved, swap badge to resolved
    if incident.get("status") in ["resolved", "cancelled", "closed"]:
        html = html.replace('id="statusBadge" class="badge-emergency">ACTIVE ALERT<', 'id="statusBadge" class="badge-resolved">RESOLVED / SAFE<')

    return HTMLResponse(content=html, status_code=200)
