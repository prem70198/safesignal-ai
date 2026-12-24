from typing import List, Set
from ...core.exceptions import ProblemException

class IncidentStatus:
    OPEN = "open"
    NOTIFIED = "notified"
    ACKNOWLEDGED = "acknowledged"
    ASSIGNED = "assigned"
    ESCALATED = "escalated"
    RESOLVED = "resolved"
    CANCELLED = "cancelled"
    CLOSED = "closed"

# State machine transition rules per Section 7 of specification
VALID_TRANSITIONS = {
    # Current State: Allowed Next States
    IncidentStatus.OPEN: {
        IncidentStatus.NOTIFIED,
        IncidentStatus.ACKNOWLEDGED,
        IncidentStatus.ESCALATED,
        IncidentStatus.RESOLVED,
        IncidentStatus.CANCELLED,
    },
    IncidentStatus.NOTIFIED: {
        IncidentStatus.ACKNOWLEDGED,
        IncidentStatus.ESCALATED,
        IncidentStatus.RESOLVED,
        IncidentStatus.CANCELLED,
    },
    IncidentStatus.ACKNOWLEDGED: {
        IncidentStatus.ASSIGNED,
        IncidentStatus.ESCALATED,
        IncidentStatus.RESOLVED,
        IncidentStatus.CANCELLED,
    },
    IncidentStatus.ASSIGNED: {
        IncidentStatus.ESCALATED,
        IncidentStatus.RESOLVED,
        IncidentStatus.CANCELLED,
        IncidentStatus.CLOSED,
    },
    IncidentStatus.ESCALATED: {
        IncidentStatus.ACKNOWLEDGED,
        IncidentStatus.ASSIGNED,
        IncidentStatus.RESOLVED,
        IncidentStatus.CANCELLED,
    },
    IncidentStatus.RESOLVED: {
        IncidentStatus.CLOSED,
    },
    IncidentStatus.CANCELLED: {
        IncidentStatus.CLOSED,
    },
    IncidentStatus.CLOSED: set(), # Terminal state
}

def transition_incident(current_status: str, new_status: str) -> str:
    """
    Validates state machine transition.
    Raises ProblemException (400 Bad Request) if transition is illegal.
    """
    allowed = VALID_TRANSITIONS.get(current_status, set())
    if new_status not in allowed:
        raise ProblemException(
            status=400,
            title="Illegal incident state transition",
            code="INCIDENT_INVALID_TRANSITION",
            detail=f"Cannot transition incident from '{current_status}' to '{new_status}'",
            extra={"current_status": current_status, "attempted_status": new_status, "allowed": list(allowed)},
        )
    return new_status
