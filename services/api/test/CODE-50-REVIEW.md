# CODE-50 security review

Branch: `agent/CODE-50-REVIEW`. Reviewed `c4fd32ab..145622fc`; starting HEAD `145622fc0de5b7dd0135eadc39a3dd20621b0f3f`. All review changes are uncommitted. No network, database connection, install, push, merge, app-page work, or migration changes.

## Findings, ordered by severity

| Severity | Attack / consequence | Status and fix |
| --- | --- | --- |
| High | An ended/expired/revoked code user signs in again, or retains a session through an unplaced membership; no current WAITING/use row means the wall disappears and ordinary routes become reachable. Disabling the feature switch also removed the wall. | Fixed: unbound code-join history remains restricted, including when entry points are disabled. A real linked person, active membership or existing member/admin role keeps its prior access. This intentionally tightens legacy code users without full membership, even with the feature switch off. |
| High | An admin of any public family branch can review and approve applicants anchored in another branch. | Fixed: family-branch authority requires verified membership of the anchor in the administered branch. Family OWNER/ADMIN and legacy branch-role checks remain family scoped. |
| High | An admin approves a WAITING request after its code was revoked/expired or its use ended; approval never rechecked the code. | Fixed: live-code/use/issuer/account/family checks inside approval; shared locks hold them through the grant. Approval takes code before request, matching revocation's lock order. |
| High | An older invitation/claim/distant-placement flow calls the shared identity grant while a family-code request waits, bypassing this review. | Fixed at `joinAccountToPerson`: another path cannot grant that family's membership while a request waits, even with the entry-point switch off. Only the explicitly reviewed request is exempt. |
| High | One admin links a protected/under-18 target, or an under-18 applicant, through the new one-person approval path. | Fixed by refusing this shortcut with `CHILD_REVIEW_REQUIRED`. No new two-person workflow was built. Children remain visible in the names-only tree by default. |
| Medium | A private-branch member issues a code: preview and request summaries reveal their first name/person ID. A formerly visible target moved into a private branch also remained named in `/me`. | Fixed: preview masks a hidden issuer; summaries mask private target, relative, issuer and placement IDs/names. Summaries deliberately use the outside-branch view, including admin summaries. |
| Medium | A blocked account reads an author's ordinary posts through Stage 1, although normal community reads hide them. | Fixed: bidirectional blocks filter list, total and detail identically. |
| Medium | A pending claimant keeps reading Stage 1 posts/events/chat after the target is marked deceased. | Fixed: the shared waiting-read check now also requires a living target. Existing archived/claimed checks remain. The request's historical status is not automatically rewritten by this read. |
| Low | A stranger puts control characters, bidi overrides, HTTP/www links or markup in their publicly displayed waiting name; NUL in a note can also cause a database error. | Fixed: validation rejects those name forms and unsafe controls in names/notes/reasons. This is input/spoofing hardening, not a claim of demonstrated script execution. |
| Low | An account belonging to Family A or holding an unplaced membership tries dedicated Family B request reads: the generic membership wall rewrites the IDs before the service can check the valid code. | Fixed: only explicit requester allowlist routes defer to their own transaction-level ownership/code/family/branch checks. Admin routes still use the general wall. |
| Low | Missing targets return before code/branch checks, while private targets perform both, creating an obvious timing distinction despite identical 404 bodies. | Reduced: both run the same code/branch checks. A unit regression verifies this path. SQL/locking timing is not constant-time and has not been benchmarked; complete timing indistinguishability is not asserted. |

## Regression evidence and checks

- `family-code-join-review.spec.ts`: original implementations from `145622fc` were temporarily substituted, then restored in a `finally` block. Fifteen regressions failed and the method/path safety matrix passed. A later additional regression for the missing-vs-hidden check path also failed before its fix. The additional switch-off alternate-grant case uses the same shared grant regression.
- Eleven new database cases in `family-code-join.integration.spec.ts` cover fresh-login withdrawal, revoke without removeWaiting, wrong public-branch admin, minor applicant, minor target, alternate grant, private issuer, blocked feed/count/detail, mixed unplaced membership, deceased target, and a target moved behind a private branch. These are written and typechecked, **not executed here**.
- `family-codes.integration.spec.ts` now rolls back 162 before 116 and reapplies 116 then 162.
- Local checks: contracts rebuilt from existing local TypeScript installation, API `tsc --noEmit -p tsconfig.json`, requested architecture/family-code Jest selection, and `git diff --check`. Final results: API typecheck PASS; requested Jest command PASS (9 suites, 51 tests); diff whitespace check PASS. Architecture baselines were not changed.
- Some unit tests check SQL/security query invariants using mocks. They do not replace execution against PostgreSQL or establish real locking behavior.

## What looked sound on inspection

- HTTP wall uses matched route metadata where available, explicit method/path allowlisting, and fail-closed fallback. HEAD/OPTIONS are denied to restricted accounts; query strings do not add permissions. Encoded/doubled slash and case variants do not turn a disallowed handler into an allowed handler. This is unit/source review, not a live reverse-proxy test.
- JWT validation checks current account, suspension, session owner/revocation/expiry and current database roles; web/native refresh paths recheck account/session state. An existing socket calls this strategy without an HTTP request and cannot use the restricted allowlist; snapshots and access rechecks repeat validation.
- Open-route architecture inventory has no new anonymous data route. New routes are guarded and have private/no-store responses. Stage 1 DTOs contain no media URLs; media reads use guarded server routes and private storage. No new presigning code was found in this change.
- Names-only tree excludes private people before counting, filters parent/spouse links to visible IDs and VERIFIED edges, excludes hidden waiting anchors, and represents closed branches without member counts. Generation values describe emitted records; no hidden-person row/edge is emitted. The minor-display setting remains unchanged.
- Feed list/detail/count share family, publication, audience and full-members-only filters; events require the request's exact family, active/public-or-community/nonrecurring status and nonhidden host. Neither queries connected-family posts. DTOs omit author identities, guest lists and RSVP counts.
- Code guessing reserves account/IP tries atomically in Redis. Submission serializes family quotas and relies on partial unique indexes for duplicate waiting claims/account-family requests. Changing accounts gives a new account quota; the code-guess IP quota remains shared. No claim of identifying a real person across accounts is made.
- Reminders select and stamp request rows with `FOR UPDATE SKIP LOCKED` in the outbox transaction; process-role checks suppress the background loop on API-only processes. This avoids two workers selecting the same unstamped reminder; downstream delivery and real multi-worker execution still need database validation.
- New export fields are restricted to the applicant's own request and exclude target/relative/issuer records; messages exported are sender-owned. Deletion closes/redacts the applicant's requests, ends uses and removes sessions/push registrations. Closed request text is redacted after the configured two-year interval; WAITING rows have no automatic age-out here.
- Migration 162 is additive; old readers/writers can ignore defaulted new columns. Its rollback removes dependent requests before removing columns. The applied migration files were not edited.

## Still needed before release

1. Run the database suites below and send failures back. No PostgreSQL tests, real concurrency/lock scheduling, refresh-cookie/native-token end-to-end tests, proxy path normalization, multi-server deliveries, or wall-clock timing measurements were run in this sandbox. The existing integration suites cover several of these paths, but their earlier builder results are not this review's execution evidence.
2. **Authorization rollback constraint:** schema compatibility does not make a pre-CODE-50 server enforce this wall. Drain old servers before enabling the join flow; do not route restricted accounts to an older server afterward. This cannot be fixed by an additive schema alone and is not implemented as deployment automation here.
3. Integrate `kft-WHO`'s `sole_admin_decisions` in the same approval transaction: record the decision/actor/original placement and seven-day deadline; connect the actual claim/change/placement record to this request's `claim_id`, `change_request_id`, `placed_person_id`, `placed_by_other_place`, `decided_by` and `undo_until`. These nullable fields alone are not an undo implementation. The shared undo must remove only the granted placement/membership/role and revoke affected sessions/push tokens while preserving later independent edits. No second undo system was built.
4. Child requests now remain waiting until the existing two-person review is used. This change does not connect that UI/workflow or invent an alternative approval rule.
5. Source review cannot establish that an applicant and a reviewer are different real people merely because their account IDs differ. Same-account recusal exists; second-account identity assurance remains outside this patch. Reviewer-demotion/private-branch-change races, distributed HTTP throttling and exhaustive alternate workflows still need targeted database/operational verification; this is not an unconditional release sign-off.

Run on the owner's disposable database runner (not a live database):

- `test/family-code-join.integration.spec.ts`
- `test/family-code-join-surface.integration.spec.ts`
- `test/family-codes.integration.spec.ts`
- `test/family-code-refusal.integration.spec.ts`
- `test/distant-join.integration.spec.ts`
- Neighboring identity suites matching claims, invitations, newcomers, QR join and person merge, plus account-deletion/profile-export/retention suites: the shared identity grant now refuses pending family-code reviews.

Changed production files: `modules/auth/{family-wall,half-approved-wall}.ts`, `modules/claims/person-join.ts`, `modules/family-code-join/{family-code-join-access,family-code-join.policy,family-code-join.service}.ts` under `services/api/src`. Tests and this report are under `services/api/test`. No shared app.module/package/lockfile files changed. The pre-existing untracked package-store directory was untouched.
