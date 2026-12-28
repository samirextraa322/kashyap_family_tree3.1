# SEVERAL R5 join choices and scoped lifecycle hand-off

Story: SEVERAL R5 / requested lifecycle slice of R11. Branch `agent/SEVERAL`, starting and final HEAD `16cd3181`. All changes are uncommitted, as requested. No push, merge, deployment, installation or real database migration.

## Done

All new behavior uses `FAMILY_SEVERAL_ENABLED` and stays dormant by default. Existing independent entry-point switches remain required. Migration 168 is additive; migrations 166 and 167 are unchanged.

Joining accepts a private `joinProfile` on family-code requests, claims, exact-invitation redemption and relative-invitation answers. Choose `{copyFromFamilyId}` or new `{fullName, nameLanguage, photoAssetId}` details (a null photo clears it). The server checks an owned active placed membership, captures names/photo once under transaction locks, and stores no source-family identifier in the snapshot. Family-facing replies omit the snapshot. Waiting requests do not edit the destination person. Approval applies the snapshot in the joining transaction; terminal status changes clear it on decline, cancellation, withdrawal or closure. Later source edits do not propagate. Pending copies retain their photo asset even when its source-family photo is removed. Legacy photos initialize before first capture. Unsafe/evidence/quarantined media is not copied.

Added `POST /families/:id/leave`, `POST /families/:id/unlink`, and owner-only `DELETE /families/:id/members/:accountId`. Each ends just that place and its pending code access, local roles and branch assignments; genealogy people, photos, posts and account sessions remain. The sole owner receives `FAMILY_HAND_OVER_FIRST`, including an owner who is alone. Path/header/query/body family selectors must agree. Start preserves the old pin and existing places; concurrent starts with the same request identity return one family. A login with no active place can start as a newcomer. Existing handover serialization is covered by concurrent-owner tests. The first family's existing separate administration policy remains unchanged.

Code and relative-invitation provenance now checks the issuing place rather than the account's legacy pointer. Relative-invitation withdrawal accepts an explicit private `familyId`, allowing withdrawal from B while A remains active. Shared TypeScript contracts describe the new private choice.

## Regression and compatibility proof

- Thirteen lifecycle regressions failed against original HEAD sources, restored in a finally block, and pass with the implementation. The old run used diagnostics-disabled ts-jest because the new service methods do not exist in that version; failures were runtime/HTTP assertions.
- Two additional photo regressions were run against the preceding implementation: source removal changed a pending asset to `DELETED`, and a first joining request captured a null legacy photo. Both now pass. Their proof restored only the preceding photo service and capture helper, isolating these defects.
- The newcomer context regression failed with the original context reader: one failed, five passed; all six pass now.
- Migration 168 tests pending-choice rollback refusal, terminal cleanup, clean rollback and reapplication. The full migration upgrade/rollback neighbor passes.
- The identical HTTP compatibility test was run against archived `85c854a9` sources and current sources with the switch explicitly false. It covers 23 cases, including successful claims, invitations, code joining/withdrawal, start retries and ownership retries. It intercepts `pg.Client.prototype.query` once, counting both public and transactional SQL without pooled-client double counting. Responses normalize wall-clock timestamps and randomized bearer material; consistent UUID aliases preserve identity relationships across replies. All other response content, statuses and counts match. Disabled new routes make zero database calls.

The existing family-code all-route sweep was extended with exact absent-route assertions for the three new disabled routes. Its other refusal assertions were not broadened.

## Final verification

268 tests pass across 36 individual files; normal and strict API typechecks pass. All seven architecture files pass. Contracts compile with their existing `tsc` build script. The installed pnpm launcher failed on its local metadata database; the same existing compiler was invoked directly through the memory wrapper, with no install. `git diff --check` passes.

Every heavy process ran sequentially through `~/.cache/kft-heavy.sh`; each Jest invocation selected one file with one worker (the supplied database runner uses in-band execution). The database checks used the supplied local disposable-database wrapper. No full suite, container, Flutter or admin build was run. Test processes exited and temporary photo storage was removed; shared test services were left running.

| Check | Final result |
|---|---|
| `several-family-jwt` | PASS: Test Suites: 1 passed, 1 total; Tests:       6 passed, 6 total; Time:        6.3 s |
| `request-place` | PASS: Test Suites: 1 passed, 1 total; Tests:       3 passed, 3 total; Time:        5.687 s, estimated 6 s |
| `relative-invitations` | PASS: Test Suites: 1 passed, 1 total; Tests:       5 passed, 5 total; Time:        3.854 s, estimated 6 s |
| `family-code-join-review` | PASS: Test Suites: 1 passed, 1 total; Tests:       18 passed, 18 total; Time:        12.275 s |
| `test/architecture/boundaries.spec.ts` | PASS: Test Suites: 1 passed, 1 total; Tests:       3 passed, 3 total; Time:        3.683 s, estimated 4 s |
| `test/architecture/declared-packages.spec.ts` | PASS: Test Suites: 1 passed, 1 total; Tests:       1 passed, 1 total; Time:        3.423 s, estimated 4 s |
| `test/architecture/families.spec.ts` | PASS: Test Suites: 1 passed, 1 total; Tests:       2 passed, 2 total; Time:        3.417 s, estimated 4 s |
| `test/architecture/open-routes.spec.ts` | PASS: Test Suites: 1 passed, 1 total; Tests:       3 passed, 3 total; Time:        12.217 s, estimated 16 s |
| `test/architecture/prepared-article-pictures.spec.ts` | PASS: Test Suites: 1 passed, 1 total; Tests:       10 passed, 10 total; Time:        3.436 s, estimated 4 s |
| `several-family-joins.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       4 passed, 4 total; Time:        8.869 s, estimated 9 s |
| `several-family-reads.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       9 passed, 9 total; Time:        10.062 s |
| `claim-creation-resolution.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       10 passed, 10 total; Time:        9.002 s, estimated 10 s |
| `m4-claims-workflow.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       8 passed, 8 total; Time:        9.021 s |
| `relative-invitations.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       21 passed, 21 total; Time:        12.365 s |
| `person-invitations.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       12 passed, 12 total; Time:        9.808 s |
| `family-start.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       11 passed, 11 total; Time:        9.632 s |
| `family-admins.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       19 passed, 19 total; Time:        12.486 s |
| `undone-join.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       7 passed, 7 total; Time:        9.641 s |
| `account-deletion.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       1 passed, 1 total; Time:        8.605 s |
| `family-memberships.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       11 passed, 11 total; Time:        11.581 s, estimated 14 s |
| `link-sample-review.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       5 passed, 5 total; Time:        10.277 s |
| `several-family-context` | PASS: Test Suites: 1 passed, 1 total; Tests:       6 passed, 6 total; Time:        6.033 s |
| `claims.service` | PASS: Test Suites: 1 passed, 1 total; Tests:       6 passed, 6 total; Time:        8.946 s |
| `claims-read-surface` | PASS: Test Suites: 1 passed, 1 total; Tests:       2 passed, 2 total; Time:        5.72 s |
| `family-code-join` | PASS: Test Suites: 1 passed, 1 total; Tests:       6 passed, 6 total; Time:        5.96 s |
| `family-code-decisions` | PASS: Test Suites: 1 passed, 1 total; Tests:       8 passed, 8 total; Time:        8.754 s |
| `family-code-recovery` | PASS: Test Suites: 1 passed, 1 total; Tests:       3 passed, 3 total; Time:        5.852 s |
| `family-code-join.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       33 passed, 33 total; Time:        23.332 s |
| `typecheck` | PASS: compiler passed |
| `strict` | PASS: compiler passed |
| `test/architecture/ratchets.spec.ts` | PASS: Test Suites: 1 passed, 1 total; Tests:       5 passed, 5 total; Time:        3.946 s, estimated 6 s |
| `test/architecture/family-sql.spec.ts` | PASS: Test Suites: 1 passed, 1 total; Tests:       1 passed, 1 total; Time:        4.557 s, estimated 5 s |
| `several-family-off-parity.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       1 passed, 1 total; Time:        11.381 s |
| `several-family-lifecycle.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       15 passed, 15 total; Time:        10.457 s, estimated 11 s |
| `several-family-photos.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       3 passed, 3 total; Time:        8.36 s |
| `account-deletion-media.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       1 passed, 1 total; Time:        8.209 s |
| `migration-168.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       1 passed, 1 total; Time:        5.303 s |
| `migration-upgrade.integration` | PASS: Test Suites: 1 passed, 1 total; Tests:       8 passed, 8 total; Time:        8.735 s |

## Switch-off driver calls against 85c854a9

| Case | Calls | HTTP status |
|---|---:|---:|
| `claims-invalid` | 6 | 400 |
| `invitation-invalid` | 6 | 400 |
| `relative-invitation-invalid` | 6 | 404 |
| `code-request-invalid` | 6 | 400 |
| `family-mine` | 13 | 200 |
| `family-start` | 36 | 201 |
| `family-start-retry` | 18 | 201 |
| `invitation-issue` | 23 | 201 |
| `invitation-redeem` | 30 | 201 |
| `code-issue` | 17 | 201 |
| `code-preview` | 29 | 200 |
| `code-submit` | 36 | 201 |
| `code-withdraw` | 23 | 200 |
| `owner-handover-retry` | 19 | 200 |
| `relative-issue` | 32 | 201 |
| `relative-answer` | 34 | 200 |
| `relative-withdraw` | 11 | 200 |
| `claim-submit` | 31 | 201 |
| `claim-resolve` | 14 | 201 |
| `claim-withdraw` | 20 | 201 |
| `leave-switch-off` | 0 | 404 |
| `unlink-switch-off` | 0 | 404 |
| `member-remove-switch-off` | 0 | 404 |

## Not done / release boundary

The R5 plan explicitly retains migration 166's release guard: real second placed memberships/claims remain blocked outside disposable fixture opt-in. This change does not remove that barrier or advertise the several-family capability. Enabling real second places is blocked on the later privacy/fleet release gates in document 21, not on a test failure in this hand-off. UI, aggregate feeds, later socket/job/content work and production activation are not part of this server slice. Keep the switch off until those gates and review are complete.

Next step: supervisor reviews this uncommitted diff and migration 168, including its pending-data rollback refusal, then continues the later release gates. There are no commits to merge from this turn.

## Files

Shared surfaces include the contracts package and auth context/walls. No `app.module.ts`, package manifest, lockfile, architecture baseline or `.github` files changed. The pre-existing untracked Windows-named pnpm cache directory is untouched.

- `packages/contracts/src/claims.ts`
- `packages/contracts/src/families.ts`
- `packages/contracts/src/family-code-join.ts`
- `packages/contracts/src/person-invitations.ts`
- `services/api/src/database/repositories/families.ts`
- `services/api/src/database/repositories/family-code-waiting.ts`
- `services/api/src/modules/auth/family-context.ts`
- `services/api/src/modules/auth/family-wall.ts`
- `services/api/src/modules/auth/half-approved-wall.ts`
- `services/api/src/modules/claims/claims.service.ts`
- `services/api/src/modules/claims/person-invitations.service.ts`
- `services/api/src/modules/claims/person-join.ts`
- `services/api/src/modules/claims/relative-invitations.controller.ts`
- `services/api/src/modules/claims/relative-invitations.service.ts`
- `services/api/src/modules/families/families.controller.ts`
- `services/api/src/modules/families/families.service.ts`
- `services/api/src/modules/family-code-join/family-code-join-access.ts`
- `services/api/src/modules/family-code-join/family-code-join.service.ts`
- `services/api/src/modules/genealogy/linked-adult.ts`
- `services/api/src/modules/profile/profile.service.ts`
- `services/api/test/family-code-join.integration.spec.ts`
- `services/api/test/several-family-context.spec.ts`
- `database/migrations/168_join_profile_choices.down.sql`
- `database/migrations/168_join_profile_choices.sql`
- `services/api/src/database/repositories/join-profile.ts`
- `services/api/test/fixtures/several-off-85c854a9.json`
- `services/api/test/migration-168.integration.spec.ts`
- `services/api/test/several-family-lifecycle.integration.spec.ts`
- `services/api/test/several-family-off-parity.integration.spec.ts`
- `docs/redesign/SEVERAL-R5-LIFECYCLE.md`
