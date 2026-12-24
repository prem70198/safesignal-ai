import math
from datetime import datetime, timezone
from typing import Any, Dict, Optional, Tuple

INDOOR_POOR_ACCURACY_THRESHOLD_M = 50.0
OUTDOOR_GOOD_ACCURACY_THRESHOLD_M = 35.0

CAMPUS_ZONES = [
    {"id": "zone_hostel_a", "name": "Hostel Block A", "lat": 18.5522, "lng": 73.8262, "radius_m": 85.0},
    {"id": "zone_library", "name": "Central Library", "lat": 18.5514, "lng": 73.8280, "radius_m": 75.0},
    {"id": "zone_student_ctr", "name": "Student Center", "lat": 18.5508, "lng": 73.8295, "radius_m": 80.0},
    {"id": "zone_science_labs", "name": "Science Labs", "lat": 18.5498, "lng": 73.8270, "radius_m": 90.0},
    {"id": "zone_dining_hall", "name": "Dining Hall", "lat": 18.5502, "lng": 73.8304, "radius_m": 70.0},
    {"id": "zone_main_gate", "name": "Main Campus Gate", "lat": 18.5532, "lng": 73.8250, "radius_m": 90.0},
]


def haversine_meters(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """Returns great-circle distance in meters between two WGS-84 coordinates."""
    r = 6371000.0
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlambda = math.radians(lng2 - lng1)
    a = math.sin(dphi / 2.0) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlambda / 2.0) ** 2
    return r * 2.0 * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))


def nearest_campus_zone(lat: float, lng: float) -> Tuple[str, float]:
    """Finds closest campus zone and distance in meters."""
    best_name = "Main Campus"
    best_dist = float("inf")
    for zone in CAMPUS_ZONES:
        d = haversine_meters(lat, lng, zone["lat"], zone["lng"])
        if d < best_dist:
            best_dist = d
            best_name = zone["name"]
    if best_dist > 1500.0:
        return "Nearby Off-Campus Area", best_dist
    return best_name, best_dist


def _format_minutes_ago(iso_ts: Optional[str], now_utc: Optional[datetime] = None) -> str:
    if not iso_ts:
        return "recently"
    try:
        parsed = datetime.fromisoformat(iso_ts.replace("Z", "+00:00"))
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=timezone.utc)
        now = now_utc or datetime.now(timezone.utc)
        mins = max(0, int((now - parsed).total_seconds() // 60))
        if mins == 0:
            return "just now"
        if mins == 1:
            return "1 minute ago"
        return f"{mins} minutes ago"
    except Exception:
        return "recently"


def evaluate_location_fix(
    *,
    latitude: float,
    longitude: float,
    accuracy_m: float,
    at_iso: str,
    prior_outdoor: Optional[Dict[str, Any]] = None,
    client_outdoor: Optional[Dict[str, Any]] = None,
    now_utc: Optional[datetime] = None,
) -> Dict[str, Any]:
    """
    N-07: Evaluates raw GPS fix accuracy, updates/preserves last good outdoor fix,
    and avoids false indoor polygon jumps by returning an honest 'Last seen near ...' hint.
    """
    good_outdoor = prior_outdoor or client_outdoor
    is_indoor_low_accuracy = accuracy_m > INDOOR_POOR_ACCURACY_THRESHOLD_M

    if accuracy_m <= OUTDOOR_GOOD_ACCURACY_THRESHOLD_M:
        good_outdoor = {
            "latitude": latitude,
            "longitude": longitude,
            "accuracy_m": accuracy_m,
            "at": at_iso,
        }

    anchor_lat = good_outdoor["latitude"] if (is_indoor_low_accuracy and good_outdoor) else latitude
    anchor_lng = good_outdoor["longitude"] if (is_indoor_low_accuracy and good_outdoor) else longitude
    zone_name, _ = nearest_campus_zone(anchor_lat, anchor_lng)

    if is_indoor_low_accuracy:
        ref_time = good_outdoor.get("at") if good_outdoor else at_iso
        age_str = _format_minutes_ago(ref_time, now_utc=now_utc)
        display_hint = f"Last seen near {zone_name}, {age_str} (\u00b1{round(accuracy_m)}m indoor/weak GPS)"
        confidence = "low_indoor"
    elif accuracy_m <= 25.0:
        display_hint = f"{zone_name} (\u00b1{round(accuracy_m)}m GPS)"
        confidence = "high"
    else:
        display_hint = f"Near {zone_name} (\u00b1{round(accuracy_m)}m)"
        confidence = "medium"

    return {
        "last_good_outdoor": good_outdoor,
        "campus_zone_label": zone_name,
        "is_indoor_low_accuracy": is_indoor_low_accuracy,
        "location_confidence": confidence,
        "location_hint": display_hint,
    }
