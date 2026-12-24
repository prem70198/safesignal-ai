#!/usr/bin/env python3
"""
SafeSignal - Wearable Badge Virtual Simulator
Emulates physical Nordic nRF / ESP32-S3 BLE wearable badge sensor telemetry:
- Hardware SOS single-tap button
- Sudden acoustic energy spike + IMU acceleration (AI distress trigger)
- Badge battery telemetry
- Tether break / sudden BLE disconnection
"""

import sys
import time
import json
import urllib.request
import urllib.error

BACKEND_API = "http://localhost:4000/api/incidents"

def send_alert(trigger_type, wearer_name="Ananya Sharma", network_mode="data"):
    payload = {
        "wearerName": wearer_name,
        "wearerPhone": "+91 98765 43210",
        "campusId": "CAMPUS-ENG-HOSTEL-A",
        "location": {
            "lat": 18.52043,
            "lng": 73.85674,
            "accuracy": 4.8
        },
        "triggerType": trigger_type,
        "networkMode": network_mode,
        "notes": f"Triggered from Virtual BLE Badge (Device ID: C3-7F2A). Trigger: {trigger_type}"
    }

    req = urllib.request.Request(
        BACKEND_API,
        data=json.dumps(payload).encode('utf-8'),
        headers={'Content-Type': 'application/json'}
    )

    try:
        with urllib.request.urlopen(req, timeout=5) as response:
            res_data = json.loads(response.read().decode())
            print(f"\n[OK] Broadcasted to Campus Gateway! Status: {response.status}")
            print(f"Incident ID: {res_data.get('incident', {}).get('id')}")
            print(f"Google Maps Link: {res_data.get('mapsUrl')}")
    except urllib.error.URLError as e:
        print(f"\n[INFO] Backend Gateway not running or unreachable ({e.reason}).")
        print("Locally simulated payload:")
        print(json.dumps(payload, indent=2))

def print_menu():
    print("\n" + "="*56)
    print("      SAFESIGNAL WEARABLE BADGE VIRTUAL SIMULATOR")
    print("      BLE Peripheral: SafeSignal-C3-7F2A (Nordic MCU)")
    print("="*56)
    print("1. [Button Tap] Trigger Manual SOS (One-tap button)")
    print("2. [Acoustic + Motion] Trigger AI Distress Prompt (Shout + Jolt)")
    print("3. [Offline SMS Mode] Trigger SOS with No Data (SMS Fallback)")
    print("4. [Tether Break] Simulate Badge Disconnect / Snatch")
    print("5. [Battery Telemetry] Simulate Battery at 15% (Low Power Alert)")
    print("6. Exit")
    print("="*56)

def main():
    while True:
        print_menu()
        choice = input("Select badge sensor action (1-6): ").strip()
        if choice == '1':
            print("\n[BADGE] Physical button pressed! Emulating immediate SOS packet over BLE...")
            send_alert("manual_sos", network_mode="data")
        elif choice == '2':
            print("\n[BADGE] Microphone detected sound peak (-18dB) + IMU detected 4.2G acceleration!")
            print("[BADGE] Signalling phone to open 'Are you okay?' confirmation prompt...")
            send_alert("ai_prompt_confirmed", network_mode="data")
        elif choice == '3':
            print("\n[BADGE] SOS button pressed with Wi-Fi/Cellular Data disabled!")
            print("[BADGE] Switching to DLT-compliant SMS fallback payload (< 2 KB)...")
            send_alert("manual_sos", network_mode="sms_fallback")
        elif choice == '4':
            print("\n[BADGE] RSSI dropped to -98dBm! BLE connection lost.")
            print("[PHONE] Dead-man's trigger: 'Badge disconnected. Are you okay?' prompt initiated.")
        elif choice == '5':
            print("\n[BADGE] Battery telemetry broadcast: 15% (3.4V). Re-charge reminder queued.")
        elif choice == '6':
            print("Simulator closed.")
            sys.exit(0)
        else:
            print("Invalid option, choose 1 to 6.")
        time.sleep(1)

if __name__ == '__main__':
    main()
