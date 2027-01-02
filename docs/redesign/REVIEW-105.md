# REVIEW-105

Review of version 82 (`a4d4f59b`) through version 85 on `agent/REVIEW-105`. Read-only code review; no tests, Flutter, database, browser, internet, or commits. Only this review document is edited.

Severity: 1 = urgent security/data integrity; 2 = significant incorrect behaviour; 3 = limited impact.

## Proved findings


### F1 — Invalidated pages can put their old contents back (severity 2)

- **File/line:** `apps/mobile/lib/services/page_memory.dart:30` (`changed`), `:25–26` (`keep`); real writers include `screens/community_screen.dart:451–473` and `screens/home_dashboard.dart:282–320`.
- **Steps:** Mina opens the community list and reads Suman's post. A push arrives while that page is still open; `newsArrived(push: true)` clears page memory. Mina leaves the page before another list response arrives, then opens it again.
- **Actual:** `changed()` clears entries without advancing the epoch. The old page's dispose still passes `keep`'s epoch check and writes its pre-push list back, with a new ten-minute timestamp. The reopened page restores that list as admitted, with no stale marker, while refreshing. The same mechanism defeats mutation invalidation.
- **Expected:** An invalidated page cannot repopulate memory with the state from before invalidation.
- **Smallest repair:** Advance the write generation on `changed()` too; let a page capture a new generation only after it accepts a fresh response. Preserve the separate session/privacy semantics if needed.
- **Proof:** Complete `PageMemory`, `newsArrived`, community init/dispose/quiet-refresh, and Home remember/restore paths read. No runtime test run.

### F2 — A successful refresh leaves withdrawn reply cards active (severity 2)

- **File/line:** `apps/mobile/lib/screens/home/home_feed_controller.dart:319–325,362–365` and `_whenAtTop` at `:191–200`.
- **Steps:** Mina has Suman's pending link/addition card on Home, scrolls down more than 80 pixels, and backgrounds the app. Suman withdraws the request. Mina resumes; the quiet refresh succeeds and returns no such request.
- **Actual:** The entire replacement list, including removals, is buffered in `_waitingTop`. The old card remains in `incomingLinks`/`_toConfirm` and therefore `needsReply()`, even though the server has positively removed it. `_good` simultaneously marks that kind fresh. Scrolling back up does not apply the buffer; the obsolete card can still be opened/answered until Mina taps the new-items banner or explicitly refreshes. Server validation may reject the answer; this is not proof of an unauthorized server write.
- **Expected:** Remove withdrawn/decided cards immediately, and update changed existing cards; buffer only newly inserted cards that would move the reader's position.
- **Smallest repair:** Reconcile the existing lists against the returned IDs/statuses before buffering new entries, as the post refresh already does. Mark the displayed data fresh only when the corresponding update is applied.
- **Proof:** Read complete link/addition loading, buffering/apply, `needsReply`, resume callback, and reply-card rendering/navigation paths. No runtime test run.

### F3 — The family sending can still take requester → tree after the preliminary check (severity 2)

- **File/line:** `services/api/src/modules/change-requests/family-sending.service.ts:155–160`; downstream `change-requests.service.ts:203–206,214` and `family-add.service.ts:197–208,211–212`.
- **Steps:** With family creation/scope switches enabled, Mina owns a small family with one other active account, Suman. (1) Mina's bulk sending A evaluates `foundingAlone` as false. (2) Suman leaves and commits. (3) A takes Mina's `family-add:` requester lock. (4) Mina's concurrent single addition B now evaluates `foundingAlone` as true and takes the global tree lock. (5) A reaches `submitInside`, evaluates `foundingAlone` again as true, and waits for B's tree lock. (6) B reaches `assertUnderLimit` and waits for A's requester lock.
- **Actual:** A holds requester → waits tree; B holds tree → waits requester. PostgreSQL must abort a participant as a deadlock. The new early check does not guarantee its stated ordering because its answer is not stable under READ COMMITTED.
- **Expected:** Every sending that can later take the tree lock must acquire it before the requester lock, without a membership-dependent gap.
- **Smallest repair:** Take tree before requester unconditionally for this sending path, or abort/retry the transaction before acquiring tree if the founder condition became true after taking requester. Do not lock the roster first and introduce another inversion.
- **Proof:** Read complete `send`/`sendOne`, `submitInside` through its terminal returns, `foundingAlone`, `assertUnderLimit`, and `FamiliesService.leave`. Leaving changes active memberships without acquiring the requester lock. This is conditional on existing switches being enabled; none were enabled for this review. No concurrency test run.

### F4 — “Keep message” can announce that a removed message stays (severity 2)

- **File/line:** `apps/mobile/lib/screens/reported_thing_screen.dart:303–325,692–699`; `services/api/src/modules/chat/chat.service.ts:1180–1197`.
- **Steps:** Suman's message has two independent open reports R1 and R2. Mina opens it and chooses “Keep message”, entering the editor whose sentence says the message stays in the chat. Before she submits, Arun resolves R1 as REMOVED. Mina submits. Her resolve for R1 gets 409 and is silently skipped; R2 is still OPEN, so its DISMISSED resolve succeeds.
- **Actual:** Dismissing R2 does not restore the message or check its deleted state. Since one report succeeded, the phone returns KEPT and displays “The message stays. The report is closed.” Suman's message remains deleted for everyone. The same stale-state problem is possible even if Mina's loaded set only contains R2.
- **Expected:** If the content has been removed since the moderator inspected it, reload and offer “Only the report is closed”; do not report that content was kept.
- **Smallest repair:** In the resolve transaction, read `deleted_at` under the existing message row lock and reject a stale keep decision (with a distinguishable conflict), or return the actual content state and use that to choose the phone result. Do not swallow that conflict as an already-decided report. Re-read after mixed/conflicting batch results.
- **Proof:** Read the complete screen, confirmation editor hand-off, all `_decide` terminal paths, `reportedThingResult`, and complete `ChatService.resolveReport`. The server serializes rows but has no deleted-state precondition on DISMISSED. No runtime test run.


## Coverage and suspicions

1. **Merged reads (TRIPS-99/TRIPS-103):** inspected old/new person summaries, tree expansion and names, circle walks/settings, elder choices, chat reach, and event detail extras. Considered no links, archived/redirected people, empty arrays, repeated edges, null branches, several families and viewers without a person. No additional answer-parity defect proved. This is a static conclusion, not a claim of exhaustive equivalence.
2. **Phone memory/shared requests (PHONE-104):** F1 and F2 proved. Read session/family binding and response checks in `_sendNow`, sharing keys/timer, invalidation, page restore/dispose, and Home loading. No cross-account response-sharing defect proved.
3. **Lock order (FIX-102):** F3 proved. Also inspected QR ask/answer/finish, relative invitation confirmation, distant second yes, resubmission, and parent replacement. QR sign-in inside the transaction defers external audit delivery; that is not evidence of slow external work under tree lock. No additional slow-work finding proved.
4. **Reported things (REPORTS-100):** F4 proved. Read full phone screen and server resolve functions, including own-content restrictions and cancel/close mappings.

**Separate unproved concern:** event cancellation and report closure are separate HTTP operations. A cancellation can commit before report resolution fails. The screen reloads after failure; I have not treated this as a false-success finding without a stronger end-to-end product requirement. A failure-injection check would establish the recovery experience.

No Jest, Flutter, database, browser, internet, typecheck, or test-queue wait was used. No code changed, no commit made. The pre-existing untracked Windows-named package-store directory was left alone.

## Three to repair first

1. **F3:** close the lock-order race; it can abort otherwise valid family additions and block unrelated tree work while waiting.
2. **F1:** prevent invalidated pages from repopulating memory with pre-change content.
3. **F4:** make the keep decision and success sentence agree with the current message state.

Then repair **F2**, removing obsolete reply cards immediately while buffering only new cards.

## Hand-off

Story: REVIEW-105. Branch: `agent/REVIEW-105`. Reviewed HEAD: `b377337c7`; baseline: `a4d4f59b`. Changed file: only `docs/redesign/REVIEW-105.md`. Commits: none. Tests added/run: none, per reviewer instructions; all findings are static proofs with explicit interleavings. Integration/runtime validation remains for the repair owners.
