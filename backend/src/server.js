const express = require('express');
const cors = require('cors');
const http = require('http');
const { WebSocketServer } = require('ws');

const app = express();
const port = process.env.PORT || 4000;

app.use(cors());
app.use(express.json());

// In-memory data store for campus pilot
let activeIncidents = [];
let auditLogs = [
  {
    id: 'audit-001',
    incidentId: 'inc-991',
    wearerName: 'Ananya Sharma',
    action: 'SYSTEM_HARDWARE_CHECK',
    details: 'Badge paired & 4 sensors verified',
    timestamp: new Date(Date.now() - 3600000).toISOString()
  }
];

let smsOutbox = [];

// Helper: Broadcast to all connected WebSockets (Guard Dashboards)
function broadcast(event, data) {
  const message = JSON.stringify({ event, data, timestamp: new Date().toISOString() });
  wss.clients.forEach(client => {
    if (client.readyState === 1) { // OPEN
      client.send(message);
    }
  });
}

// 1. Health check
app.get('/api/health', (req, res) => {
  res.json({ status: 'healthy', system: 'SafeSignal Campus Emergency Gateway', activeCount: activeIncidents.length });
});

// 2. Incident Intake (< 2 KB payload requirement)
app.post('/api/incidents', (req, res) => {
  const {
    wearerName,
    wearerPhone,
    campusId,
    location,
    triggerType, // 'manual_sos', 'ai_prompt_confirmed', 'ai_unconfirmed_timeout'
    networkMode,  // 'data', 'sms_fallback'
    notes
  } = req.body;

  const incidentId = 'inc-' + Math.floor(1000 + Math.random() * 9000);
  const now = new Date().toISOString();

  const newIncident = {
    id: incidentId,
    wearerName: wearerName || 'Ananya Sharma',
    wearerPhone: wearerPhone || '+91 98765 43210',
    campusId: campusId || 'CAMPUS-STUDENT-8841',
    location: location || { lat: 18.5204, lng: 73.8567, accuracy: 8.5 },
    triggerType: triggerType || 'manual_sos',
    confirmationState: triggerType === 'ai_unconfirmed_timeout' ? 'Unconfirmed, no reply' : 'Confirmed by user',
    networkMode: networkMode || 'data',
    status: 'ACTIVE',
    createdAt: now,
    lastUpdate: now,
    assignedResponder: null,
    notes: notes || 'Distress signal received from SafeSignal app.'
  };

  activeIncidents.unshift(newIncident);

  // If in SMS fallback mode, simulate DLT SMS generation
  if (networkMode === 'sms_fallback') {
    const mapsUrl = `https://maps.google.com/?q=${newIncident.location.lat},${newIncident.location.lng}`;
    const smsMessage = `[SAFESIGNAL EMERGENCY] ${newIncident.wearerName} needs help! Last known location: ${mapsUrl} (Dial 112 or Campus Security: 020-25601000). Reply OK to acknowledge.`;
    smsOutbox.unshift({
      id: 'sms-' + Date.now(),
      recipient: 'All Trusted Contacts & Guard Desk',
      message: smsMessage,
      sentAt: now
    });
  }

  // Audit
  auditLogs.unshift({
    id: 'audit-' + Date.now(),
    incidentId: incidentId,
    wearerName: newIncident.wearerName,
    action: 'INCIDENT_CREATED',
    details: `Trigger: ${newIncident.triggerType} (${newIncident.confirmationState}) via ${newIncident.networkMode}`,
    timestamp: now
  });

  // Real-time broadcast to control room
  broadcast('INCIDENT_ALERT', newIncident);

  res.status(201).json({
    success: true,
    incident: newIncident,
    mapsUrl: `https://maps.google.com/?q=${newIncident.location.lat},${newIncident.location.lng}`
  });
});

// 3. Update Location (GPS breadcrumbs during active SOS)
app.put('/api/incidents/:id/location', (req, res) => {
  const { id } = req.params;
  const { lat, lng, accuracy } = req.body;

  const incident = activeIncidents.find(i => i.id === id);
  if (!incident) {
    return res.status(404).json({ error: 'Active incident not found' });
  }

  incident.location = { lat, lng, accuracy: accuracy || 5.0 };
  incident.lastUpdate = new Date().toISOString();

  broadcast('LOCATION_UPDATE', { id, location: incident.location, lastUpdate: incident.lastUpdate });

  res.json({ success: true, location: incident.location });
});

// 4. Resolve Incident (With Safety PIN or Duress PIN)
app.put('/api/incidents/:id/resolve', (req, res) => {
  const { id } = req.params;
  const { pin, wasFalseAlarm, resolutionNotes } = req.body;

  const incidentIndex = activeIncidents.findIndex(i => i.id === id);
  if (incidentIndex === -1) {
    return res.status(404).json({ error: 'Active incident not found' });
  }

  const incident = activeIncidents[incidentIndex];
  const isDuress = pin === '9876'; // Duress silent alarm trigger

  if (isDuress) {
    // Covert duress escalation: App appears safe, dashboard escalates silently
    incident.confirmationState = 'CRITICAL: Forced Duress Cancellation';
    incident.status = 'DURESS_UNDERCOVER';
    broadcast('INCIDENT_DURESS_TRIGGERED', {
      id,
      wearerName: incident.wearerName,
      alert: 'Hostage or forced PIN entry suspected! Keep monitoring location silently.'
    });

    auditLogs.unshift({
      id: 'audit-' + Date.now(),
      incidentId: id,
      wearerName: incident.wearerName,
      action: 'DURESS_PIN_ENTERED',
      details: 'Duress PIN 9876 used. Maintained covert live surveillance.',
      timestamp: new Date().toISOString()
    });

    return res.json({ success: true, covertDuress: true });
  }

  // Normal cancellation
  incident.status = 'RESOLVED';
  incident.resolvedAt = new Date().toISOString();
  incident.wasFalseAlarm = wasFalseAlarm;
  incident.resolutionNotes = resolutionNotes || 'Wearer entered verified PIN and confirmed safe.';

  // Remove from active list
  activeIncidents.splice(incidentIndex, 1);

  auditLogs.unshift({
    id: 'audit-' + Date.now(),
    incidentId: id,
    wearerName: incident.wearerName,
    action: 'INCIDENT_RESOLVED',
    details: `Resolved with verified PIN. False alarm: ${wasFalseAlarm ? 'YES' : 'NO'}`,
    timestamp: incident.resolvedAt
  });

  broadcast('INCIDENT_RESOLVED', { id, wasFalseAlarm });

  res.json({ success: true, incident });
});

// 5. Get Active Incidents (Control room queue)
app.get('/api/incidents/active', (req, res) => {
  res.json({ incidents: activeIncidents });
});

// 6. Get Audit Logs
app.get('/api/incidents/audit', (req, res) => {
  res.json({ auditLogs });
});

// 7. Get SMS Outbox (For testing/inspecting offline delivery)
app.get('/api/sms/outbox', (req, res) => {
  res.json({ outbox: smsOutbox });
});

// Create HTTP and WebSocket server
const server = http.createServer(app);
const wss = new WebSocketServer({ server });

wss.on('connection', (ws) => {
  console.log('Campus Security Dashboard connected via WebSocket');
  ws.send(JSON.stringify({ event: 'INITIAL_STATE', data: { activeIncidents } }));

  ws.on('message', (msg) => {
    try {
      const parsed = JSON.parse(msg);
      if (parsed.action === 'ASSIGN_RESPONDER') {
        const inc = activeIncidents.find(i => i.id === parsed.incidentId);
        if (inc) {
          inc.assignedResponder = parsed.responderName;
          broadcast('RESPONDER_ASSIGNED', { incidentId: inc.id, responderName: parsed.responderName });
        }
      }
    } catch (e) {
      console.error('Invalid WS message', e);
    }
  });
});

server.listen(port, () => {
  console.log(`SafeSignal Emergency Backend & WebSocket server running on port ${port}`);
});
