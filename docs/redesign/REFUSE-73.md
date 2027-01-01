# REFUSE-73 — undo a refusal

Branch: agent/REFUSE-73. No commit, push, merge or deployment.

- Added admin undo-decline with the decision route's guards and throttle.
- Identity transaction locks family admins, code, request, applicant and place.
- Only an eligible visible-request admin can undo within the stored deadline.
- Returns to WAITING; clears decision/reason/deadline and every first child yes.
- Rechecks place, other waiting requests, membership and family waiting limit.
- Reopens the same use only with live issuer/sharing/family/code checks and room.
- Ended sign-in sessions stay ended. Access still needs an admin's approval.
- Audit records who undid, previous decider and hadReason; never reason text.
- Added a bilingual refusal-undone notice in the shared notice catalogue.
- That catalogue is the sole production edit outside family-code-join on server.
- Reminder adds adminsTold while retaining reminded:true and existing limits.
- Mobile shows quiet undo on fresh/reopened refusals inside the deadline.
- Copy distinguishes approval undo in My family from refusal undo here.
- Zero recipients says nobody could be told, points to top chat; button says tried.
- Missing adminsTold keeps the existing sentence for older servers.
- Refused applicants reload on open/resume/refresh; renewed waiting reloads data.

Old apps receive additive reminder data and the existing undoUntil detail field.
They keep their existing reminder wording and have no refusal-undo button.
No contracts change or migration: existing CHECK constraints allow this state.
No feature flag, sign-in, ritual, calendar or session restoration change.

Verification: API typecheck passed; original family-code and architecture tests
passed (49 tests). Initial eight new unit tests passed here and all eight failed
against HEAD's old service (runtime diagnostics disabled for that old-code run).
Database and Flutter cases are authored for manager execution, not claimed passed.
Dart formatter parsing passed; no whole-file production formatting applied.
Final focused run: 72 tests passed across 12 suites, including nine new units.

Not looked at: database execution, Flutter analyze/tests/screenshots, real devices,
TalkBack, live notification delivery, real network, or the rest of the product.

## Manager's changes

- A refused request was on no list, so undo was lost as soon as the admin left
  the page. `GET admin/families/:id/requests?refused=true` lists those that can
  still be undone (same visibility rule, newest 20) and My family shows them.
  An older server ignores the word and answers with those waiting; the app
  leaves them out.
- A code filled by others no longer blocks the undo: this use was counted when
  the code was entered.
- The list loads again however the page is left (also by Back).
- Only a refused person's page asks the server again; withdrawing ends the
  session, and asking then would sign them out of the closing page.
- Pull to refresh looks as on every other page. Sentences shortened.
