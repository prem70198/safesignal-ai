import unittest
from app.core.exceptions import ProblemException
from app.modules.incidents.state_machine import IncidentStatus, transition_incident

class TestIncidentStateMachine(unittest.TestCase):
    def test_valid_lifecycle_transition(self):
        status = IncidentStatus.OPEN
        
        # open -> notified
        status = transition_incident(status, IncidentStatus.NOTIFIED)
        self.assertEqual(status, IncidentStatus.NOTIFIED)
        
        # notified -> acknowledged
        status = transition_incident(status, IncidentStatus.ACKNOWLEDGED)
        self.assertEqual(status, IncidentStatus.ACKNOWLEDGED)
        
        # acknowledged -> assigned
        status = transition_incident(status, IncidentStatus.ASSIGNED)
        self.assertEqual(status, IncidentStatus.ASSIGNED)
        
        # assigned -> resolved
        status = transition_incident(status, IncidentStatus.RESOLVED)
        self.assertEqual(status, IncidentStatus.RESOLVED)
        
        # resolved -> closed
        status = transition_incident(status, IncidentStatus.CLOSED)
        self.assertEqual(status, IncidentStatus.CLOSED)

    def test_valid_cancellation_from_open(self):
        status = transition_incident(IncidentStatus.OPEN, IncidentStatus.CANCELLED)
        self.assertEqual(status, IncidentStatus.CANCELLED)
        status = transition_incident(status, IncidentStatus.CLOSED)
        self.assertEqual(status, IncidentStatus.CLOSED)

    def test_valid_escalation_flow(self):
        status = transition_incident(IncidentStatus.OPEN, IncidentStatus.ESCALATED)
        self.assertEqual(status, IncidentStatus.ESCALATED)
        status = transition_incident(status, IncidentStatus.ASSIGNED)
        self.assertEqual(status, IncidentStatus.ASSIGNED)

    def test_illegal_transition_raises_problem_exception(self):
        # Cannot jump from open directly to closed
        with self.assertRaises(ProblemException) as ctx:
            transition_incident(IncidentStatus.OPEN, IncidentStatus.CLOSED)
        self.assertEqual(ctx.exception.code, "INCIDENT_INVALID_TRANSITION")
        self.assertEqual(ctx.exception.status, 400)

    def test_terminal_closed_state_immutable(self):
        # Cannot transition out of closed
        with self.assertRaises(ProblemException) as ctx:
            transition_incident(IncidentStatus.CLOSED, IncidentStatus.OPEN)
        self.assertEqual(ctx.exception.code, "INCIDENT_INVALID_TRANSITION")

if __name__ == "__main__":
    unittest.main()
