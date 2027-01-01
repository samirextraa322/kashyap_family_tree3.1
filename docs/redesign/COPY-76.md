# COPY-76 — account copy and exact branch undo

Branch `agent/COPY-76`; no commit, push or migration.
Settings adds “A copy of my information” in Account, above account deletion.
Deletion adds a quiet “Keep a copy first” below the existing account actions.
The copy page explains included records, omissions and safe file storage.
Only Save requests `/profile/export`; no export content enters widget state or logs.
The existing chat attachment channel saves `bansaj-my-copy-YYYY-MM-DD.json`.
Only native `true` says saved; native null says the save window closed.
False/error, offline and rate-limit answers get their own single sentence.
BusyLine stays; the page clears its result on session changes.
Tagged Android cancellation drops pending save bytes when the page closes or identity changes.
iOS has no save implementation on this existing channel: it reports failure honestly.
Waiting applicants already have export permission and account Settings access.
No approval, sign-in, limit, audience or feature flag changed; Shraddha stays off.

Export adds account-owned reports: chat, posts, comments, events/photos,
claim disputes and duplicate reports, including the caller's duplicate report note.
Only own text/status and report metadata are selected, never targets or reviewer notes.
Family-code requests and several other own notes already existed;
the several-family shape also adds the caller's relationship text and name language.
Both export versions retain their existing shape and gain `reports`.
Creation adds `changeId`; History adds `branchId`, with unchanged undo checks.
Mobile matches both IDs and requires History's `canUndo`; it never guesses by name.
Undo uses the existing confirmation and route; success/lost reply rereads the list.
A lost reply stays unconfirmed; branch Undo also opts out of gateway replay.
Old apps ignore the additive fields; old servers yield no immediate Undo offer.

Checks: installed contracts compiler and API typecheck passed.
Focused unit + architecture: 8 suites / 26 tests passed; final focused units: 2 passed.
Both new unit regressions failed as expected against original production sources.
Dart formatter parsed changed Dart; Flutter/database tests were authored, not executed.
Manager: run copy_76_test.dart, MINE-75/BRANCH-74, server_wait and family_branches;
run copy-76, data-export, several-family-notices-export and branch-moves DB specs.
Callers reviewed: branch controller/create service, new-branch result/list/receipt,
branch History parsing/detail, export controller and the route-specific HTTP replay rule.
Not looked at: real phone saves, native compilation, TalkBack, screenshots, live server,
Flutter/database execution or the rest of the API. LEFT-70.md is absent in this checkout;
its duplicate-note storage was checked in migration 179 and the report export query.

## Manager's changes

- The answer stands above the button and is scrolled into view; below it, large
  text hid it under the screen edge.
- What is and is not in the copy is read as short lines, not two long paragraphs.
- The ten-minute limit is told in minutes, rounded up, not in seconds.
- Checked here: 101 database tests, the 38 tests of this change and the
  neighbouring app pages. Saving on a real phone is still not tried.
