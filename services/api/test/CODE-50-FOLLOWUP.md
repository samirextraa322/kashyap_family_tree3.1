# CODE-50 follow-up hand-off

Story: CODE-50-REVIEW. Branch: `agent/CODE-50-REVIEW`. No commit or push by this agent, as requested. Server/contracts/database only; no edits to `apps/`.

## Behaviour and app contract

- Waiting accounts retain the exact existing `HALF_APPROVED_ALLOWLIST`. `POST /families` while a live request waits returns `403 WITHDRAW_FAMILY_CODE_REQUEST_FIRST`; the transaction also enforces the same error code (`409` for a direct service call). Withdraw the request first.
- Ended unbound accounts have an additional explicit newcomer entry list, independent of `FAMILY_CODE_JOIN_ENABLED`. Revoked/expired codes whose request row still says WAITING are treated as ended for entry permissions. An inactive/archived issuer also makes that code unusable. Entry features keep their existing switches and eligibility checks.
- Ordinary family access is never granted by code history. `accountFamiliesSql` excludes code-history accounts from invitation/code fallback and the legacy first-family fallback unless they have genuine membership/person/authority. Search can return `200` with an empty list; ordinary posts/events/chat/person-detail routes remain `403 HALF_APPROVED_ACCESS_RESTRICTED`. Newcomer/history lists filter family-derived names through that same family rule. Dedicated invitation previews still validate their own invitation.
- `GET /family-code-join/me` and request DTOs redact former-family names and person identifiers after ending. A stale WAITING row with no working code is presented as `status: ENDED_CODE_REVOKED`, `reviewState: COMPLETED`; this is an effective response status. Submitting a new request in the same family also closes that stale historical row and code use in the replacement transaction, so its unique waiting slot cannot block re-entry.
- Existing `POST /family-code-join/admin/requests/:id/decide` supports the same APPROVE / OTHER_PLACE / DECLINE bodies. Adult approval is final immediately, including with multiple admins. It makes an approved profile claim, an approved ADD_ME change request when a person was created, and a `sole_admin_decisions` row in the same transaction. All placement seam fields are populated; `change_request_id` is null for an existing record. `mayDecideAlone` supplies the existing alone rule; there is no second rule. Existing unplaced membership is placed and its previous state recorded for undo.
- For children, the first admin approval returns HTTP 200 with `status: WAITING`, `reviewState: ONE_MORE_ADMIN_NEEDED`, `firstApprovalAt`, and `firstApprovalPlacement`. No identity/membership/person is created by this first yes. A second different active admin or active account of a verified parent on the chosen existing record submits the **same placement** to the same decide route. Parent confirmation of a newly created record is unavailable because there is no recorded child-parent edge yet; another admin can confirm it. Pending requests appear in the existing family list/detail for eligible parents too.
- `reviewState` is `WAITING_FIRST_APPROVAL`, `ONE_MORE_ADMIN_NEEDED`, or `COMPLETED`. `firstApprovalPlacement` is null or an existing `FamilyCodeJoinAdminDecisionDto` containing the saved placement (no reviewer account ID); hidden person IDs are omitted. Approval reasons may differ; the placement must match.
- Child refusals: `409 CHILD_REVIEW_REQUIRED` with `reason: NO_OTHER_CONFIRMING_ACCOUNT` when nobody else can confirm; `reason: REVIEWER_NOT_ELIGIBLE` for an ineligible reviewer; `409 SECOND_REVIEWER_MUST_DIFFER` for a repeated reviewer; `409 CHILD_PLACEMENT_CHANGED` for a different placement. To change a saved placement, withdraw and submit again. Inactive/demoted first reviewers no longer count; an admin can save a fresh first approval when another eligible reviewer exists.
- Existing `GET /claims/alone-decisions?familyId=...` and `POST /claims/alone-decisions/:id/undo` list/undo these approvals for seven days, including two-person child approvals. No new routes. Undo restores WAITING, clears the first approval, removes the claim's membership/role, ends sessions/push registrations, and emits `FAMILY_CODE_JOIN_UNDONE` for the applicant. A person made only by that approval is archived using the existing untouched-record rules; later use keeps the record. An existing record is kept. Unplaced state is restored when applicable. Existing `UNDO_NOT_POSSIBLE` and `DECISION_NOT_FOUND` answers are unchanged.

## Mobile calls inspected (read-only audit)

Sources: `screens/start/{family_step,start_family_screen,ask_to_be_added_screen,waiting_screen,join_invitation_screen,qr_scan_screen}.dart`, `screens/person_invitation_screen.dart`, `widgets/family_code.dart`, and `services/{newcomer,families,relative_invitations,qr_join,distant_join,genealogy_api_service,waiting_additions}.dart`.

- Profile/flags: GET `/capabilities`, GET `/profile/me`, POST `/profile/onboarding` (already allowed).
- Start: GET `/families/mine`, POST `/families`.
- Find/ask/wait: GET `/genealogy/search`; GET `/newcomers/waiting`; POST `/newcomers/ask`, `/newcomers/remind`; GET `/change-requests/my-waiting`, `/change-requests`, `/genealogy/link-requests?relations=all`, `/claims/mine`; POST `/change-requests/:id/withdraw`, `/genealogy/link-requests/:id/withdraw`, `/claims/:id/withdraw`.
- Invitations: POST `/relative-invitations/open`, `/relative-invitations/answer`; GET `/relative-invitations/progress`; POST `/relative-invitations/withdraw`; GET `/person-invitations/mine`; POST `/person-invitations/redeem`.
- QR signed-in journey: POST `/qr-join/member/open`, `/ask`, `/finish`, `/stop`; GET `/qr-join/me`. The anonymous QR entry/finish routes remain their existing unauthenticated flow.
- Family-code box currently calls legacy POST `/genealogy/family-codes/redeem`. The newer `/family-code-join/{preview,tree,requests,me}` flow remains available under its switch. Issuer code creation/list/revocation is not added to newcomer permissions.
- Distant/unplaced entry: the server supports POST `/distant-join/invites/accept`, `/distant-join/unplaced/accept`; GET `/distant-join/unplaced/me`, `/me/invites`, `/me/chats`, `/me/chat`; POST `/distant-join/unplaced/me/chat`, `/chat/block`, `/chat/unblock`, `/chat/messages/:messageId/report`, `/leave`; POST `/distant-join/paths/drafts`, `/paths/submit`. No literal calls to the two accept URLs were found in the current mobile tree; they are server entry counterparts. The inspected mobile helpers expose the own-unplaced/chat/path calls and issuer/reviewer flows. Member/admin invitation issuance, placing others, family lists, and second-yes reviewer routes remain outside newcomer permissions.

## Schema and surfaces

Migration `163_family_code_child_review.sql` plus `.down.sql` adds nullable first-review actor/time/fingerprint, chosen target/relative references, and placement details. No existing migration edited. Merge registrations cover both new person references; a merge invalidates a pending first yes. Branch wall registration covers chosen review references. Export includes only the applicant's first-review timestamp; deletion and retention clear all first-review fields. Existing GET route inventory covers these unchanged routes and existing tables. Notification catalog and neutral push text include the undo notice.

Production files changed: repositories `families`, `family-code-waiting` (new), `family-notices`, `person-merge`; auth `half-approved-wall`, `family-wall`; claims `person-join`, `alone-decisions.service`; families service; family-code-join service/access and new child-review helper; genealogy link service; newcomer service; waiting-additions service; profile export/deletion; retention categories; push text; contracts `family-code-join.ts`; migration 163 pair. No app.module/package/lockfile changes.

## Verification

- Contracts rebuilt alone using its existing local TypeScript executable (the package build script is `tsc`). The npx pnpm launcher waited without output and was stopped; nothing was installed.
- API `tsc --noEmit -p tsconfig.json`: PASS, including the final replacement-of-expired-request change. Final focused rerun: 4 suites / 35 tests PASS.
- One-worker selected unit/architecture run: **15 suites, 92 tests PASS**. Includes new `family-code-recovery.spec.ts` and `family-code-decisions.spec.ts`, existing family-code/review/surface unit tests, link requests, account deletion, retention, and all `test/architecture`.
- Red proof: temporarily substituted the pre-change half-approved wall and family-code service from HEAD, plus the pre-change alone-decisions service from the index; ran both new unit files; **11 tests failed for the old behaviours** (entry still blocked, no shared undo record, child approval stops, repeated/no-other reviewer answers wrong, undo does not restore WAITING). Restored every production file in a finally block. The subsequent green run above used the implementation.
- A later cached Jest retry hit the temporary transform-cache quota before three suites could run. Cleared generated task-specific temporary transform entries; `--no-cache` still wrote transforms. Cleared the generated transform-cache namespace for this API workspace and reran the selected files.
- `git diff --check`: PASS. No full unit suite, DB connection, containers, commit, push, merge or deployment performed by this agent.

## Database checks required from owner

PostgreSQL was unavailable by task instruction. These files are written/typechecked, **not executed here**:

1. `test/family-code-join.integration.spec.ts` — new fresh-login/switch-off ended recovery (declined/withdrawn/revoked/expired), real family start, shared ADD_SELF undo/session end/archive, child first/repeat/recorded-parent completion, same-family replacement after expiry, 163 rollback/reapply; existing family-code checks.
2. `test/family-code-join-surface.integration.spec.ts` — fresh ended account added to full GET sweep; search returns no former-family records.
3. `test/family-codes.integration.spec.ts` — rollback test now rolls down 163 before 162/116 and reapplies in order.
4. `test/sole-admin-join.integration.spec.ts`, `test/family-code-refusal.integration.spec.ts`, `test/distant-join.integration.spec.ts`.
5. `test/merge-parts.integration.spec.ts`, `test/account-deletion.integration.spec.ts`, `test/data-export.integration.spec.ts`, `test/retention.integration.spec.ts` (schema/read/cleanup guards).
6. Neighbours: `test/link-requests.integration.spec.ts`, `test/newcomer-spouse-sibling.integration.spec.ts`, `test/family-walls.integration.spec.ts`, `test/start-right.integration.spec.ts`, and `test/family-start.integration.spec.ts`.

Real transaction scheduling, parent/admin demotion races, actual notification delivery, and full token refresh/fresh-login behaviour still require those PostgreSQL checks. Unit mocks do not establish those properties. The old security report's permanent-ended-wall and child-refusal conclusions are superseded by this follow-up. No claim of release verification without the DB run.

## Database feedback follow-up (27 Dec 2026; final state supersedes earlier verification limits)

Story CODE-50-REVIEW; branch `agent/CODE-50-REVIEW`; base `b0d13a89`. All follow-up work remains uncommitted at the owner's request. No push. The earlier behaviour/schema/app-contract sections remain applicable with these corrections:

- Only `family_code_join_requests` history triggers the unbound account wall and suppresses legacy family-access fallbacks. A migration-116 `family_code_uses` row alone preserves the prior behaviour with the join switch either off or on. Ended requests retain the family wall and the newcomer entry routes described above. Stage 0 without a request also retains existing filtered calendar responses; the surface test checks an empty list, not a blanket 403.
- The revoke test uses the existing POST `/genealogy/family-codes/:id/revoke` route as the family owner. The URL was correct; its former caller was neither issuer nor family admin, so the ownership check returned 404. The branch review test now creates its own family, records branch, people and memberships in the existing fixture, avoiding previous private-branch state and avoiding a second app's global Passport strategy.
- After withdrawal, GET `/distant-join/unplaced/me` returns exactly `{ statusCode: 404, message: 'Not Found' }` with HTTP 404. Its exact-response assertion proves no family, inviter, membership or chat data is returned.
- Both capabilities suites now expect `familyCodeJoin: false`. Retention dry run expects `closed_family_code_join_requests: 0`.
- The pending-child-review invalidation query during person merge now supplies its single parameter explicitly. The previous default supplied two values, breaking real merges. Existing merge/undo integration tests exercise this path.
- Undo push text now uses the existing Nepali family-notice translation plus the English text, with the normal separator. Previously English-only selection returned an undefined body. A regression test reproduces that failure and covers both languages and the combined text.

### Exact push contract for the app team (apps/ untouched)

Each bilingual body is sent as `Nepali / English` when the language is unknown, or just its corresponding half when selected. Titles are `वंशज` for Nepali and `Bansaj` otherwise.

| Audit/push type | Nepali body | English body | Intended page |
| --- | --- | --- | --- |
| `FAMILY_CODE_JOIN_WAITING` | परिवारको कोडबाट जोडिन अनुरोध आएको छ। | Someone asked to join with a family code. | My family → To review → this family-code request (admin) |
| `FAMILY_CODE_JOIN_APPROVED` | तपाईंको अनुरोध स्वीकृत भएको छ। | Your request to join has been approved. | My family (approved applicant) |
| `FAMILY_CODE_JOIN_DECLINED` | तपाईंको अनुरोधबारे जानकारी आएको छ। | There is news about your request. | Own family-code request result, with newcomer/start options |
| `FAMILY_CODE_JOIN_ENDED` | तपाईंको अनुरोध समाप्त भएको छ। | Your request to join has ended. | Own family-code request result, with newcomer/start options |
| `FAMILY_CODE_JOIN_CHAT_MESSAGE` | नयाँ सन्देश आएको छ। | You have a new message. | Own waiting family-code request chat (or that request's admin chat for reviewer) |
| `FAMILY_CODE_JOIN_UNDONE` | तपाईंको अनुरोध फेरि पर्खाइमा छ। | Your approval was undone. Your request is waiting again. | Own waiting family-code request/status |

All six are missing from the current mobile text recogniser. The undo type is new in this uncommitted follow-up; the other five already exist in the server base. The current server inbox destination is `/family-code-join`, while delivery target resolution currently falls through to generic `{ kind: 'family' }`; the page column above describes the app hand-off, not navigation implemented in this patch. Do not infer an identifier from lock-screen text or reopen former-family data after a request ends. App text matching/navigation tests remain for the app team; no Flutter command or apps/ edits here.

Approval undo also restores the matching code-use row (`ended_at = NULL`, `account_person_id = NULL`) in the same transaction as restoring WAITING. Approval had closed that row, so restoring only the request left the effective waiting state ended and its feed unavailable. Live-code validation still rejects revoked/expired/inactive-issuer codes. The shared-undo unit test checks the matching account/code update; the real ADD_SELF undo regression checks restored waiting permissions and feed access.

### Verification of database-feedback fixes

- Final API `tsc --noEmit -p tsconfig.json`: PASS.
- Focused unit and architecture command through `kft-heavy.sh`: **18 suites, 130 tests PASS**. Files: app-config, capabilities, BS conversion gate, family-code, family-code-join, family-code-join-review, family-code-recovery, family-code-decisions, link-requests, account-deletion, retention, push-text, and every architecture spec. No full unit suite.
- Regression proof: ran the two new legacy-use integration cases with both access-query files temporarily restored from `b0d13a89`: **both failed with the original 403**, with switch false and true. Restored both working files afterward. The new undo push-language unit test failed against the previous line with `Received: undefined`; it passes with the corrected bilingual line. Real merge/undo DB cases also exposed the one-vs-two parameter error and the restored-request/closed-use inconsistency before their fixes.
- The first DB pass reproduced failures and exposed fixture/assertion issues; the second passed surface sweep, sole-admin undo/merge, merge-parts, account-deletion and data-export. These are debugging runs, not claimed all-green runs. Original family-codes and join-29 tests were not changed for the regression; their full files passed, as did family-code-refusal, distant-join, retention and the neighbouring chat-deletion-retention file.
- Database commands use the owner's existing local disposable-database harness through `kft-heavy.sh`, with one heavy queue. The initial sandboxed attempt could not connect; the permitted local harness ran outside the network sandbox. No containers, package installs or live service access.
- Additional files changed in this feedback pass: tests `capabilities.spec.ts`, `bs-conversion-gate.spec.ts`, `retention.integration.spec.ts`, `push-text.spec.ts`; amended existing uncommitted join/surface/decision tests, auth/family-access logic, undo, merge and push text. No shared module/package/lockfile changes. No edits under apps/. Existing unrelated untracked package-store directory left untouched.

The ADD_SELF undo test now probes `/community/posts` for the restored waiting wall. `/families/mine` has a feature-switch guard that runs before JWT validation and legitimately returns 404 when family creation is off; it cannot establish the waiting wall in that configuration. The request feed remains the positive-access assertion. The legacy regression checks both successful route entry and the real `accountFamiliesSql` result for the issuer's family; it does not assume a disconnected synthetic code issuer has a kinship path to Poksis.

### Final completed results

- **Family-code join integration: 33/33 PASS**, including both legacy switch settings, revoke ownership, isolated branch review, exact empty-data 404 after withdrawal, fresh-login/switch-off ended recovery, adult shared undo/feed restoration, child two-person approval, expired replacement, and migrations 162/163 down/up.
- **Neighbour integration batch: 5 suites / 45 tests PASS**: link-requests, newcomer-spouse-sibling, family-walls, start-right, family-start.
- Across the completed focused commands, **all 17 distinct integration files identified above have passing final runs**: family-code-join, family-codes, join-29, retention, family-code-join-surface, sole-admin-join, family-code-refusal, distant-join, chat-deletion-retention, merge-parts, account-deletion, data-export, link-requests, newcomer-spouse-sibling, family-walls, start-right, family-start. The eight reported failures in the original family-code/join-29 suites plus their other cases now pass without modifying those original cases.
- Undo red proof additionally removes only the new code-use restoration block temporarily: the shared-undo regression fails because that update is absent. The original file is restored in a finally block and the full decision unit file is rerun green.
- Typecheck, 18 focused unit/architecture suites (130 tests), and final `git diff --check` PASS. The earlier “database checks required from owner” list is completed by the focused database runs recorded here; no claim of a whole-database-suite or whole-unit-suite run.
- Remaining limits: no Flutter/app validation (apps/ intentionally untouched), no real push-delivery test, and no dedicated cross-process parent/admin-demotion race test. Existing parallel claim/approval/withdraw tests did execute in the join integration suite. The app recogniser/navigation hand-off above is outstanding for the app team, as requested.
- Final hand-off: CODE-50-REVIEW, `agent/CODE-50-REVIEW`, HEAD still `b0d13a89`; **no new commit SHA, no commit, no push, no merge/deploy**. Files changed are the earlier production/schema/contracts/test list plus the feedback-pass files listed above. No app.module, package.json, pnpm-lock.yaml or .github edits.
