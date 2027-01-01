# Night Review — `agent/CONFIG-61` (for version 60)

Scope: `git diff e610655d HEAD -- services/api/src apps/mobile/lib database` (63 files).
Focus: privacy/authorization, lost/doubled data, hangs, leaks, v50–v58 compatibility, flicker/layout jumps, and missing Nepali copy. No style/taste items, no rebuilding.

## Fixed (small surgical changes with failing-first regression tests)

### 1. **HIGH** — `capabilities()` permanently sticks at `Capabilities.none` after a transient failure when a family is chosen mid-flight
- **File:** [genealogy_api_service.dart](file:///home/none/Documents/Jyphra_Projects/bansawali%20app/kft-READ/apps/mobile/lib/services/genealogy_api_service.dart#L1252-L1306)
- **Cause:** A call started with `familyPlaces.chosenFamilyId == null` sets `_capabilitiesFamilyId = null` and captures `family = null`. If the user selects Family A and calls `capabilities()` before the first request settles, `_capabilitiesScopeMatches` matches and stamps `_capabilitiesFamilyId = 'A'`. When the in-flight request fails, `catchError` checks `(_capabilitiesFamilyId == null || _capabilitiesFamilyId == family)`, which is `false` (`'A' != null`), so `_capabilities` is never cleared and `_capabilitiesFetchedAt` remains `null`. Every subsequent `capabilities()` call returns `Capabilities.none` and `refreshCapabilitiesIfStale()` exits early forever.
- **Fix:** Guard `catchError` cleanup with `identical(_capabilities, request) && _capabilitiesGeneration == generation`.
- **Proof test:** `NIGHT-61-01` in [night_review_61_test.dart](file:///home/none/Documents/Jyphra_Projects/bansawali%20app/kft-READ/apps/mobile/test/night_review_61_test.dart) — failed on unmodified code (`Expected: <2>, Actual: <1>`).

### 2. **HIGH** — Delayed comment draft restore overwrites a newly tapped reply target
- **File:** [community_comments_screen.dart](file:///home/none/Documents/Jyphra_Projects/bansawali%20app/kft-READ/apps/mobile/lib/screens/community/community_comments_screen.dart#L82-L92)
- **Cause:** `_restore()` only checked `_text.text.isNotEmpty`, unlike `chat_screen.dart` (which also checks `_replyTo != null || _pendingQuestionId != null`). If a user tapped **Reply** on Comment B before the async draft read resolved, the stale draft replaced `_text`, `_replyTargetId`, and `_replyTo` with Comment A.
- **Fix:** Added `|| _replyTargetId != null || _replyTo != null` to the `_restore()` guard.
- **Proof test:** `NIGHT-61-02` in [night_review_61_test.dart](file:///home/none/Documents/Jyphra_Projects/bansawali%20app/kft-READ/apps/mobile/test/night_review_61_test.dart) — failed on unmodified code (`Expected: empty, Actual: 'Old draft words'`).

### 3. **MEDIUM** — Shared Home like toggle ignores authoritative server `{ likesCount, isLiked }`
- **File:** [several_family_home.dart](file:///home/none/Documents/Jyphra_Projects/bansawali%20app/kft-READ/apps/mobile/lib/screens/home/several_family_home.dart#L696-L716)
- **Cause:** `PUT /community/posts/:id/like` returns `{ likesCount, isLiked, reactionType }`, but `_togglePostLike()` discarded the response and left only the optimistic `count +/- 1`, causing drift when a post was already liked/unliked elsewhere or liked concurrently.
- **Fix:** Apply `isLiked` and `likesCount` from the server map response when still on the same epoch.
- **Proof test:** `NIGHT-61-04` in [night_review_61_test.dart](file:///home/none/Documents/Jyphra_Projects/bansawali%20app/kft-READ/apps/mobile/test/night_review_61_test.dart) — failed on unmodified code (`find.text('5')` found 0, stayed at optimistic `3`).

---

## Larger / Unfixed Findings (documented with severity)

### 4. **HIGH** — Late in-flight chat/comment send after leaving and reopening wipes a newer draft
- **Files:**
  - [chat_screen.dart](file:///home/none/Documents/Jyphra_Projects/bansawali%20app/kft-READ/apps/mobile/lib/screens/chat_screen.dart#L1546-L1559)
  - [community_comments_screen.dart](file:///home/none/Documents/Jyphra_Projects/bansawali%20app/kft-READ/apps/mobile/lib/screens/community/community_comments_screen.dart#L180-L195)
- **Scenario:** User types `"First message"`, taps Send (enqueue/POST is still pending), leaves the screen (`mounted == false`), reopens the same conversation/post, and types `"Brand new draft"`. When the earlier send completes, it calls `draftStore.write(..., remaining.trim().isEmpty ? null : {'content': remaining})` unconditionally, erasing or overwriting the newer draft.
- **Proof:** Verified by temporary widget test `NIGHT-61-03` on the unmodified code:
  `Expected: 'Brand new draft'`, `Actual: <null>`. (Removed from active suite after capture so CI remains green.)
- **Suggested fix:** Add a per-key revision/expected-value compare-and-swap in `UnsentWords` / `DraftKeeper` so a completed send only clears or trims the draft if no newer draft version has been written since the send began.

### 5. **MEDIUM** — Cached `_waitingCodeJoin` traps user on `HalfApprovedShell` when `familyCodeJoin` is disabled or returns 403/404
- **File:** [personal_profile_onboarding.dart](file:///home/none/Documents/Jyphra_Projects/bansawali%20app/kft-READ/apps/mobile/lib/screens/personal_profile_onboarding.dart#L201-L248)
- **Scenario:** When `lastSeen` has a saved waiting request and `caps.familyCodeJoin` is false, `_checkWaitingCodeJoin()` still calls `loadMyFamilyCodeJoinRequests(widget.api)`. If that route returns 403/404/410 because the feature is off, `catch (_)` swallows the error and leaves the user on the cached waiting shell indefinitely.
- **Suggested fix:** Distinguish definitive HTTP 403/404/410 (clear `_waitingKey` and fall back to normal onboarding/profile) from transient network/5xx errors (keep cached waiting state).

### 6. **MEDIUM** — `NotificationInboxService.list()` fans out 5 parallel DB lanes across a 2-connection per-request cap with a 5s wait timeout
- **Files:**
  - [notification-inbox.service.ts](file:///home/none/Documents/Jyphra_Projects/bansawali%20app/kft-READ/services/api/src/modules/notifications/notification-inbox.service.ts#L383-L393)
  - [request-query-budget.ts](file:///home/none/Documents/Jyphra_Projects/bansawali%20app/kft-READ/services/api/src/database/request-query-budget.ts#L18-L38)
- **Risk:** `Promise.all` starts 5 independent lanes (`memberNames`, `eventNoticeDetails`, `requestNotices`, `relativeJoinedTexts`, `askingNotices`), while `reserveRequestConnection()` allows at most 2 active connections per request and rejects waiters after 5,000 ms (`DATABASE_REQUEST_CONNECTION_TIMEOUT`). Under elevated DB latency (>~1.7s per query), later lanes (especially `askingNotices`, which opens transactions for `forAdmin` / `toConfirm`) can time out even when the pool is healthy.
- **Note:** `res.once('close', close)` deliberately does **not** cancel already-queued waiters — confirmed by existing contract test `SPEED-59 waiter after close gets its turn and returns its place` (`test/speed-59.spec.ts`). An initial candidate patch to cancel waiters on `close` was reverted immediately after running `speed-59.spec.ts`.
- **Suggested fix:** Group or cap the fan-out concurrency to match the 2-connection per-request budget, or make multi-step detail lanes sequential after the single-query batches.

### 7. **LOW–MEDIUM** — Pull-to-refresh in comments drops reply target on older pages
- **File:** [community_comments_screen.dart](file:///home/none/Documents/Jyphra_Projects/bansawali%20app/kft-READ/apps/mobile/lib/screens/community/community_comments_screen.dart#L67-L68)
- **Scenario:** User loads older comments, taps **Reply** on a comment from page 2, then pulls to refresh (which loads only the latest page). `_replyUnavailable` flips to `true` and disables Send with *"The comment you were replying to is unavailable."* even though the comment still exists on the server.
- **Suggested fix:** Keep a fallback snapshot of `_replyTo` (or verify the parent comment via a single-comment check) when refreshing.

### 8. **LOW** — `refreshCapabilitiesIfStale()` skips `_responseChecks[response]?.call()`
- **File:** [genealogy_api_service.dart](file:///home/none/Documents/Jyphra_Projects/bansawali%20app/kft-READ/apps/mobile/lib/services/genealogy_api_service.dart#L1332-L1345)
- **Risk:** Inline generation/account/family checks currently prevent stale writes, but bypassing `_responseChecks` skips the centralized check helper used by `capabilities()` and `requestJson()`.

### 9. **LOW** — Minor observations (no action taken)
- `database.service.ts` `deadlines` WeakMap invalidation regex (`^\s*(?:SET|RESET)\b[\s\S]*\bstatement_timeout\b`) does not catch `SELECT set_config('statement_timeout', ..., false)`. No current caller does this (verified via `git grep`).
- `several-backfill.service.ts` polls `background_backfill_files` every 1–2s during the initial 60–180s `workAfter` delay instead of backing off to 10s while idle.
- `notification_inbox_screen.dart`: returning from an opened notice intentionally skips `_load()` per `WEEK-60-06`; acting on a workflow/event notice leaves its row text stale until manual refresh. Also `_readNotice` falls back to `'readAt': true` (boolean) if `readAt` is missing from the response.
- `person_photo_cache.dart`: disk key (`person:$personId:$version`) omits `familyId` while memory key includes it, so viewing the same person both scoped and unscoped caches twice in memory (disk key remains collision-safe via content-hashed `version`).
- `request-signin.ts`, `families.ts`, `calendar-event-view.ts`, `174_background_backfill_files.sql`, `175_several_families_guard.sql`, `176_calendar_notice_lookup.sql`, `home_dashboard.dart`: reviewed; no critical authz/leak/deadlock/missing-Nepali defects found.

---

## Checks Executed
- API unit & architecture tests (`services/api`): `test/speed-59.spec.ts` (12/12 PASS after reverting close-waiter patch), `test/speed-60.spec.ts` (PASS), `test/architecture/*` (PASS).
- Mobile tests (`apps/mobile`): `test/night_review_61_test.dart`, `test/capabilities_refresh_test.dart`, `test/several_family_home_test.dart`, `test/week_60_chat_draft_test.dart` (84/84 PASS).
- Real DB tests (`~/.cache/kft-pg/dbtest.sh 'speed-59|several-backfill|calendar-event-view'`): 3/3 suites, 18/18 PASS.
- No commits, pushes, installs, or device actions were performed.
