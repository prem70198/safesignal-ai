# SafeSignal Campus Response Policy & 112 Escalation Protocol (`N-06` & `D-07` / `D-02`)

This operational policy ensures every confirmed emergency alert has an active human responder, a measurable acknowledgment deadline, and an explicit fallback to **112 National Emergency Response (ERSS)** when no guard acknowledges in time.

---

## 1. Campus Security Ownership & Staffed Hours (`D-07`)
* **Named Security Owner (Pilot)**: `TBD — Assign Chief Security Officer / Hostel Warden Name & Direct Mobile` `[ ]`
* **Primary Control Desk**: Campus Main Gate Guard Room (`020-25601000`, `security@campus.edu.in`)
* **On-Call Shift Roster & Staffed Hours Window**:
  - **Day Shift (`06:00 – 18:00`)**: `TBD — Named Gate Guard & Campus Supervisor` `[ ]`
  - **Night Shift (`18:00 – 06:00`)**: `TBD — Hostel Night Patrol Officer + Gate 2 Desk` `[ ]`
  - **Off-Roster / Unstaffed Fallback Rule**: Outside staffed desk hours (or when desk status is offline), confirmed alerts escalate directly via `112` fallback guidance on the wearer's phone (`Call 112` CTA) and SMS/voice alerts to Primary Trusted Contact.

---

## 2. Routing Rules by Trigger (`D-02`)
| Trigger Type | Trusted Contacts | Campus Guard Dashboard | Acknowledgment Timer |
|---|---|---|---|
| `manual_sos`, `badge_button`, `ai_prompt_confirmed` | **Yes, immediately** | **Yes** (`Confirmed by user`) | Starts immediately (`ack_deadline_at`) |
| `ai_prompt_no_reply` (15s timeout) | **Yes**, labelled **`unconfirmed`** | **No** *(until contact or wearer escalates via `/v1/incidents/{id}/escalate`)* | Starts upon escalation |

---

## 3. Acknowledgment Timer & Automatic Escalation (`N-06`)
* **Timer Setting**: Controlled by `ESCALATION_TIMER_SECONDS` (`config.py`, technical default `120s`; final pilot SLA target to be signed off with Campus Admin: `[ ] TBD`).
* **State Progression**:
  1. When a confirmed incident enters `open` or `notified`, `ack_deadline_at = started_at + ack_timeout_seconds` is computed and broadcast to `/ws/staff`.
  2. The Security Control Room displays a live countdown (`Ack SLA: MM:SS`).
  3. If a guard or supervisor calls `POST /v1/staff/incidents/{id}/ack` before `ack_deadline_at`, the timer stops and the wearer sees `"Campus security desk acknowledged"`.
  4. If `ack_deadline_at` passes with **no acknowledgment**, the backend transitions the incident to **`escalated`**, flags `fallback_112_triggered = true`, notifies supervisors on `/ws/staff`, and alerts the wearer via `/ws/me`.

---

## 4. 112 Emergency Fallback Procedure (Who Calls & Exact Script)
* **Who Calls `112`**:
  1. **Primary**: On-duty **Campus Security Supervisor / Gate 2 Operator** immediately upon seeing an `ESCALATED` banner (or confirming severe threat after acknowledgment).
  2. **Parallel**: **Wearer** (via the 1-tap red **Call 112** button on `ActiveSosScreen`) and **Primary Trusted Contact** (via the **Dial 112 Police** button on `/t/{token}`).
* **Standard `112` Dispatch Script**:
  > *"Emergency medical/police assistance requested at **[Campus Name / Gate Landmark]**. Student **[Wearer Name]**, phone **[+91-XXXX]**, triggered a SafeSignal SOS at **[HH:MM IST]**. Live coordinates: **[Latitude, Longitude]**, accuracy **±[X] meters**. Campus Guard Patrol is en route from **[Gate/Post]**."*

---

## 5. Manual Guard Desk Drill Verification (`Section 11 · Rule 6`)
> Backend timer & escalation unit tests run automatically in CI. The physical campus drill below must be executed before pilot launch:

1. Start FastAPI backend and open `responder_dashboard/index.html` logged in as an on-duty Guard.
2. Trigger a confirmed SOS from a physical test phone and measure exact seconds until Guard acknowledgment in normal test. **Measured Time**: `______ s` `[ ]`
3. Trigger a second SOS while Guard Desk takes **zero action** until `ack_deadline_at` passes:
   - Verify incident turns **`ESCALATED`**, supervisor banner alerts, `CALL 112 FALLBACK` indicator lights up, and wearer phone receives `incident.escalated`.
4. **Guard Drill Overall Result**: `[ ]` *(Leave blank until executed with live campus guard)*
