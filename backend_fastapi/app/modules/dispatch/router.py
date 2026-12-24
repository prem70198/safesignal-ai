from typing import Any, Dict
from fastapi import APIRouter, Depends

from ...core.database import db
from ...core.security import get_current_user
from .service import dispatcher

router = APIRouter(prefix="/dispatch", tags=["Dispatch & Deliveries"])


@router.get("/queue")
def get_delivery_queue(current_user: Dict[str, Any] = Depends(get_current_user)):
    """Returns queued/delivered SMS, Push, and Voice dispatches."""
    return db.deliveries


@router.post("/process/{incident_id}")
async def process_incident_dispatch(incident_id: str, current_user: Dict[str, Any] = Depends(get_current_user)):
    """Executes pending SMS/Push/Voice dispatch attempts with retries for an incident (F-15)."""
    processed = await dispatcher.process_incident_deliveries(incident_id)
    return {"incident_id": incident_id, "processed_count": len(processed), "deliveries": processed}


@router.post("/retry-failed")
async def retry_all_pending_dispatches(current_user: Dict[str, Any] = Depends(get_current_user)):
    """Retries queued/retrying deliveries across active incidents."""
    pending = [d for d in db.deliveries if d["status"] in ["queued", "retrying"]]
    results = []
    for d in pending:
        inc = db.incidents.get(d["incident_id"])
        results.append(await dispatcher.execute_delivery_with_retries(d, incident=inc))
    return {"retried_count": len(results), "deliveries": results}
