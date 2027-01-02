# REVIEW-115

Reviewed `1b1bb1b1..d0e185717` in `services/api/src` and `apps/mobile/lib`, with `NOTICE-112.md` and the adjacent permission, request and test code. HEAD was `d0e1857173774138ebbde6009f17eaac6fcac797`. Read `~/.cache/kft-tools/builder-rules.md` first. Only this report was changed; no commit, checkout, installation or queue command was made.

## Findings, worst first

### F1 — P2: cancelling a code can deadlock with “Remind admin” even when keeping applicants

**Location:** `services/api/src/modules/genealogy/family-codes.service.ts:217`. Other end: `services/api/src/modules/family-code-join/family-code-join.service.ts:600`, `:1593`, `:1598`, and `family-code-join-access.ts:100`.

**Steps:** With a valid code and a waiting request, start the applicant's “Remind admin”. Pause after `requireActiveWaitingRequest(..., true)` locks the request. The maker cancels the code with `removeWaiting: false`: revocation locks/updates the code, then the newly added `FOR UPDATE` waits for the request. Resume the reminder: `findActiveCodeUse` needs `FOR SHARE OF c`, so it waits for revocation's code lock. Each transaction holds what the other needs.

**Certainty:** By reading the two lock paths; no concurrent database test run. The cycle already existed for revocation with removal; this change extends it to the default keep-waiting path. `remindAdmin` uses an ordinary transaction, without the identity-operation retry wrapper.

**Family impact:** One of cancelling a possibly stolen code or reminding the admin fails instead of completing. This is an intermittent action failure, not evidence that either partial transaction commits.

**Smallest repair:** Make the locking reminder path acquire the code before the request, then re-read/revalidate the locked request. Keep the same code-before-request order used by the approval path. Add a two-connection regression covering keep-waiting revocation against a reminder.

### F2 — P2: an ended request can still send “waiting” or request-chat notices to an admin

**Location:** `services/api/src/modules/family-code-join/family-code-join-notices.ts:22`.

**Steps:** Create a request and leave its `FAMILY_CODE_JOIN_WAITING` notice pending (or leave a request-chat notice awaiting retry). Revoke its code without removing waiting rows. This change sends the applicant `FAMILY_CODE_JOIN_ENDED`, but intentionally leaves the request status `WAITING`. Process the older notice: `joinReviewReceivers` accepts that status and the admin's current role; it never checks whether the code/use still works. The admin's active family membership lets delivery continue. Expiry or loss of the issuer's valid place can produce the same stale eligibility.

**Certainty:** By reading. Compare the receiver check with `requireActiveWaitingRequest` and `loadRequestDto` (`family-code-join.service.ts:1598`, `:1871`): the app's live/completed decision also requires a valid code use. This is distinct from NOTICE-112's acknowledged absence of an ended notice on natural expiry: even explicit revocation now sends an ended notice while older waiting notices remain eligible.

**Family impact:** An admin is told someone still needs attention after the applicant has been told the request ended. A request-chat notification can likewise arrive after that entry route has closed. The inspected path does not expand the saved recipient list to arbitrary new accounts.

**Smallest repair:** Require the same live code/use, issuer and family eligibility as the request page before returning review/chat receivers. Test delayed first sends and retries after revocation with kept rows and after expiry.

### F3 — P2: each inbox page returns the entire person-notice history once per page row

**Location:** `services/api/src/modules/notifications/notification-inbox.service.ts:477`–`:487`.

**Steps:** Let a member accumulate many birthday/remembrance notices, including read notices, then open a normal inbox page. `person_notices` aggregates every such row from `visible`, without the page cursor or an unread restriction. The final `LEFT JOIN page` repeats that whole JSON value on every returned page row. Node parses every copy although the code uses only `combined.rows[0].person_notices`. If any notices are held, the second execution returns another history aggregate on every page row.

**Certainty:** By reading the SQL result shape and its consumer. No database plan or timing test run. The database may compute the uncorrelated aggregate once; the repeated wire payload and parsing still follow from the result shape.

**Family impact:** A small page becomes increasingly expensive as the family's notice history grows, causing slow notice opening and avoidable API memory use. The added transfer/parsing cost grows with both page size and retained person-notice history.

**Smallest repair:** Return page rows as one JSON array beside a single facts array and count, or fetch the facts once separately. On the second read, return only the filtered page/count. Preserve the full permission check needed for unread counts; simply limiting facts to the page would make those counts wrong.

### F4 — P3: title shrinking also changes pages at normal letter size

**Location:** `apps/mobile/lib/widgets/look/look_parts.dart:324`; concrete caller: `apps/mobile/lib/screens/my_change_requests_screen.dart:1045`.

**Steps:** At normal text scale, open an existing addition/change request on a narrow phone, with the back button and “All my requests” action present. The new `BarTitle` always puts the title in `FittedBox(scaleDown)`. When “Additions and changes” exceeds the remaining app-bar width, it scales the whole title down. Previously the ordinary `Text` used the app bar's normal text size and overflow handling. No large-letter threshold guards this change.

**Certainty:** By reading widget constraints and the unconditional wrapper; no Flutter rendering test run. Exact rendered size depends on the font and available width.

**Family impact:** The page heading becomes smaller for someone who has not enlarged their letters, reducing readability and changing the normal-size page. This is a functional text-sizing difference, not a colour or style preference.

**Smallest repair:** Use the original `Text` below the large-letter threshold; apply the fitted treatment only above it. Add a normal-scale narrow-width comparison alongside the large-letter tests.

## Checked and found right by reading

- **Tree SQL versus `isRecordVisible`, for non-archived records:** anonymous/unplaced readers get PUBLIC non-minors; the claiming account gets self access even without a viewer Person; a viewer Person sees itself; CLOSE, RELATIVES and LINE keys have the same record-visibility bypass; global admins bypass the filter; branch admins/verifiers bypass it only for branches accepted by `isAuthorizedAdmin`. Branch collection includes both legacy branch fields and per-role assignments, then delegates authority to that same engine. Mixed-role assignments do not turn an unrelated branch into an administered branch. Both PUBLIC fallbacks use the paired `livingMinorSql`/`isLivingMinor` rule. I found no new hidden-person count leak in this comparison.
- **Archived records:** tree queries explicitly exclude them, including for admins, whereas the general privacy engine permits authorized admins to inspect archived records. The tree exclusion already existed in the old reader; it is not a newly introduced count leak. Counts and candidates in the new neighbourhood query both exclude archived records.
- **300-person limit:** the root consumes a cache slot, SQL candidates use the remaining cache allowance, and already cached IDs are excluded. Spouses consume the same budget. Counts use visible edges before the candidate limit, and names are requested for drawn IDs. I found no path in the inspected code that emits more than 300 people; this was not a database execution proof.
- **Applicant results:** ended intents are inserted inside the transaction that ends the request. Changed rows are returned before notices are made. Later place-taking closure skips a code already revoked, avoiding another ended notice for that kept request. The joining applicant is excluded by the claimed-account comparison. Own-result delivery, inbox output and tap targets remove family name/id, and a hidden reviewer does not suppress the applicant's own generic result.
- **Later delivery:** the dispatcher routes retries and device eligibility callbacks through the new receiver checks. Reminder retries re-evaluate `reminderTarget`; person notices use shared facts/circle/wall checks. Inbox list, read operations and Home unread calculations have corresponding person-notice checks. These are inspected paths, not a claim that every race is tested or fixed.
- **Claims of waiting jobs:** the changed claims use `= ANY(ARRAY(SELECT ... LIMIT ... FOR UPDATE SKIP LOCKED))`, rather than the repeatedly evaluated `IN` form described in NOTICE-112. I found no remaining old form in the reviewed changed statements.
- **Large letters:** card width and generation-label spacing are guarded by the large-letter threshold; person-finder labels preserve their previous placement at normal size. Many migrated dialogs already specify `scrollable: true`, keeping their action area separate from scrolling title/content.

## Limits and remaining dialog check

No tests were run: no database tests, Flutter tests, heavy queue script, whole suite or typecheck. No findings above are labelled test-proved. I read the added tree, notice and large-letter tests as supporting context, without treating their assertions as executed evidence.

I cannot confirm that every dialog button remains reachable. One concrete case still needing a Flutter check is the request-chat report dialog at `apps/mobile/lib/screens/new_family/distant_join_flows.dart:1188`: it uses the new wrapper with its default `scrollable: false`, a non-scrolling text/field Column, and the keyboard can reduce its available height. Exercise 320px width, 2x letters, keyboard open, in both languages, and verify entering a reason and tapping Submit. This is a **suspicion of retained overflow**, not a proved new unreachable-button regression; the previous dialog also lacked scrolling. If reproduced, enable scrolling for that dialog and add a keyboard-open regression.

No production files or tests were changed. No repair was implemented. The pre-existing untracked Windows-named package-store directory was left untouched.
