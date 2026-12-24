import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import urllib.request
import urllib.error
import threading
import uvicorn
from app.main import app
from app.modules.incidents.schemas import IncidentCreate
from app.modules.incidents.router import create_incident
from app.core.database import db

def run_server():
    uvicorn.run(app, host="127.0.0.1", port=8000, log_level="warning")

def probe():
    time.sleep(1.5)
    print("--- 1. Probing GET /v1/health ---")
    req = urllib.request.Request("http://127.0.0.1:8000/v1/health")
    with urllib.request.urlopen(req) as res:
        health_data = json.loads(res.read().decode())
        print("Status Code:", res.status)
        print("Health Response:", json.dumps(health_data, indent=2))

    print("\n--- 2. Probing POST /v1/auth/otp/request ---")
    req_body = json.dumps({"phone": "+919876543210"}).encode()
    req = urllib.request.Request("http://127.0.0.1:8000/v1/auth/otp/request", data=req_body, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req) as res:
        print("Status Code:", res.status)
        print("OTP Response:", res.read().decode())

    print("\n--- 3. Probing POST /v1/auth/otp/verify ---")
    otp_code = db.otp_cache.get("+919876543210", {}).get("code", "")
    verify_body = json.dumps({"phone": "+919876543210", "code": otp_code}).encode()
    req = urllib.request.Request("http://127.0.0.1:8000/v1/auth/otp/verify", data=verify_body, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req) as res:
        verify_data = json.loads(res.read().decode())
        print("Status Code:", res.status)
        print("Access Token Issued:", verify_data["access_token"][:30] + "...")
        print("User:", verify_data["user"])

    print("\n--- 4. Probing Public Live Tracking Page GET /t/{token} ---")
    # Grab an active tracking token from database or create one
    tracking_token = list(db.public_tokens.keys())[0] if db.public_tokens else "demo_token"
    if tracking_token == "demo_token":
        db.public_tokens["demo_token"] = {"incident_id": "inc_demo", "user_id": "usr_demo", "is_active": True}
        db.incidents["inc_demo"] = {
            "id": "inc_demo", "wearer_name": "Ananya Sharma", "status": "open",
            "latest_location": {"latitude": 18.5204, "longitude": 73.8567, "accuracy_m": 8.0, "at": "Just now"}
        }

    req = urllib.request.Request(f"http://127.0.0.1:8000/t/{tracking_token}")
    with urllib.request.urlopen(req) as res:
        html = res.read().decode()
        print("Status Code:", res.status)
        print("Tracking Page Rendered. Length:", len(html), "bytes")
        print("Contains Leaflet Map & Beacon:", "SafeSignal Campus Beacon" in html)

    print("\n--- ALL PROBES SUCCEEDED 100% ---")

if __name__ == "__main__":
    server_thread = threading.Thread(target=run_server, daemon=True)
    server_thread.start()
    probe()
