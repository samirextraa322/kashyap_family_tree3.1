# SEVERAL R12 — two-family HTTP privacy matrix

The requested HTTP matrix is complete. All 48 integration files have passing final results; the slowest final file took 27.771 seconds. Inventory: 564 live routes, comprising 218 GET and 346 mutation routes. No commit, push, migration change or deployment was made. The production switch remains off by default; disposable matrix apps boot with `FAMILY_SEVERAL_ENABLED=true`.

## Coverage and implementation

`test/support/two-family-fixture.ts` supplies marked fictional A/B families, their local people (including a minor and deceased person), branches, integrity-valid photos and real private bytes, posts, events, scoped group chats, notices/deliveries, changes, claims, codes and draft documents. Accounts are M in both, a/b in one each, A administrator who is ordinary in B, outsider, waiting A, ended B and suspended. A separate existing unrelated family exercises unauthorized selectors. A personal family-null M/b chat is an explicit account-data exception.

The checked-in `privacy-routes.json` must exactly match the initialized Nest app's live routes, including aliases. Every entry supplies callers, parameter mappings and request bodies. Tests cover each account with A/B/missing/unrelated headers, response bodies, headers and binary canaries, foreign IDs versus unknown IDs, and independent foreign-body probes on local paths. Admin comparisons cover every live route in B. Positive controls prevent empty/denied fixtures from masquerading as privacy proof.

A test-only transactional row-mutation ledger covers every public table, including children, receipts, jobs and outboxes. Only harness-created sessions and request analytics are excluded. Autonomous journal writes are covered; committed-write and rollback controls verify the ledger. No row data is logged. Each route's probes roll back afterward. This is an HTTP proof, not an RLS, pooled-connection, websocket or serializable-concurrency proof.

Production files changed: `common/family/profile-asset-scope.ts`, `common/family/self-person.ts`, `modules/auth/auth.controller.ts`, `modules/auth/email/email-auth.service.ts`, `modules/auth/guards/branch.guard.ts`, `modules/claims/claims.service.ts`, `modules/genealogy/genealogy.controller.ts`, `modules/notifications/notification-inbox.service.ts`, and `modules/profile/profile.service.ts` (all under `services/api/src`). New support files and matrix/compatibility tests are under `services/api/test/support` and `services/api/test/several-privacy-*`. No shared application module, package manifest, lockfile or architecture baseline was edited.

## Leaks and fixes

- Profile media processing/retry and claims evidence distinguished foreign assets from absent ones. Source scope now precedes ownership, scanner state and signature handling. Detached former avatars fail closed. Local original-byte positive controls pass.
- Self-profile output exposed other-family role/branch assignments. Enabled responses use canonical selected-place assignments. Off responses retain legacy serialization.
- Self fact/privacy edits used the immutable legacy person pointer instead of the selected person. Both now resolve and lock the live membership inside the transaction. A revocation-after-authentication regression prevents stale self-write authority; A stays unchanged when B is edited.
- Branch guard errors echoed guessed person/branch IDs. Errors are neutral; the legacy `Branch mismatch` phrase remains for compatibility.
- Unsupported preference fields were echoed. They are not echoed now. New role/profile/preference field checks run only when enabled; disabled behavior ignores extra fields.
- Shared email normalization dereferenced non-string input, and duplicate evaluation dereferenced missing names. Both now give neutral client refusals.
- Push receipt acknowledgement could return a B delivery ID and modify B delivery state while A was selected. The update now checks its outbox's source family. The focused regression failed in both directions without the predicate and passes with it.

Original-code evidence: the focused validation file had four behavioral failures; integrity-valid original media tests had five failures out of six; the receipt test had two failures without its new predicate. Corresponding forward tests pass. Earlier hash-based timing runs and incomplete-fixture results are superseded by the ledger runs below.

## Lead compatibility review

Sign-in, refresh and logout retain their original unknown-field handling in both modes; the added refusals were removed. Mobile native verification retains `otpSessionId`, `code` and all `deviceInfo` fields (`deviceId`, `platform`, `appVersion`); native rotation retains `refreshToken` and `nextRefreshToken`. Tests exercise mobile body-token logout and portal cookie-only logout separately, including ignored legacy metadata. Portal role bodies retain `userId`, `role`, optional `branchId`. Profile bodies retain `occupation`, `education`, `biography`, `currentAddress`, nested `privacy`; disabled legacy `current_address` and `privacySettings` aliases are tested. Portal preference tests use its six boolean fields and literal default values. Unknown disabled preference fields are ignored without echoing them.

Client source review covered `apps/mobile/lib/services/genealogy_api_service.dart`, the privacy screen, `apps/admin/src/lib/api-client.ts`, member role actions and profile form. Available history across the tree-49 / CODE-50 boundary `a4865c1b` through HEAD contains client changes `9c4b3f66` and `c0308382`; all-ref review additionally found startup/loading/time-zone changes, not new fields on these account transports. The repository's pubspec is `1.0.0+1` and has no v50–v56 tags: this is source-payload compatibility evidence, not an assertion that release APKs were executed.

`several-privacy-off-profile.integration.spec.ts` loads the HEAD implementation and compares actual HTTP response text byte-for-byte for both `/me` and `/profile` with the switch off. Both pass. Signed-media URL generation is stubbed identically during comparison to remove expiry nondeterminism. App source has no matches for the removed guard texts; two existing tests match `Branch mismatch`, which is preserved. The authority caller suite passes.

## Intentional permissions and owner questions

`privacy-exceptions.json` records decisions 5, 12, 24 and 28 and T11. Account directories/exports expose only independently permitted own data. M's personal direct conversation remains private to its participants across place switches; scoped groups remain isolated. Authentication/session operations may change own account security state and audit records when extra fields are ignored; those fields are not family resource selectors. Receipt bodies use their supported `appState` field; the opaque path ID selects the delivery.

No owner answer is needed for the fixes above. The owner supplied the binary-to-commit mapping for builds 50–56 on 29 December 2026; it is recorded below. Device execution and activation remain separate gates. Other production feature gates retain their configured values; no open cultural/ritual decision was activated. Connected-household rules have an explicit decision-12 entry; these unrelated fixture families have no consented household connection. Flutter/APKs were not run.

## R12 remainder: released source mapping (29 December 2026)

| Signed build | Exact source commit (owner supplied) | Build result | Source call sites |
|---|---|---|---:|
| 56 | `bfea2d6b131bb6e14eaa0fc7904a37cb3fcbfe3d` | success | 333 |
| 55 | `6d4ed1d8ff6d4008cd2333f5f85d1b7f8130ba90` | success | 333 |
| 54 | `119940c3e99b7d4697a851fa1468f3baf448980d` | success | 333 |
| 53 | `85c854a9e88906b47dccf72c8b8daf49e9a5cc3d` | success | 333 |
| 52 | `053f08e0b9d7c28248f595649317586381dcb4fc` | success | 332 |
| 51 | `3da2416367717ef0cbf021e7a5aa86a24b5cfd60` | failure; excluded from released fleet | 332 |
| 50 | `342fae853091938591034e44e531e95b096a9652` | success | 332 |

Read-only `git show <sha>:apps/mobile/lib/...` supplied the [method/path/body expression inventory](SEVERAL-R12-released-requests.md). `scripts/inventory-r12-mobile.py` reproduces it and `services/api/test/fixtures/r12-released-mobile.json`, retaining exact calls and their builders per build. Counts exclude development-preview code and transport declarations; they include JSON-helper callers, direct `_send` calls, native refresh, health, multipart and socket setup. They are source call sites, not distinct routes or proof of APK execution. Dynamic paths, body variables and spreads remain visible expressions rather than guessed field values.

Builds 50–52 have identical extracted request expressions (51 did not release). Build 53 adds GET `/families/:familyId/branch-ancestors`. Build 54 adds local `boundAccountId` guards to the existing GET `/genealogy/family-codes/mine` and POST `/genealogy/family-codes` calls; that changes no wire field. Builds 54–56 have identical extracted request expressions.

`several-privacy-released-apps.integration.spec.ts` uses one-place account a without `x-family-id`, with the several-family switch both off and on. Source-derived route probes compare successful old response fields and successful statuses against enabled responses. Separately, positive workflows assert local search/person/tree/post/event data and real profile/privacy/preferences, branch posting, comments, likes, follows and keyed creation bodies. Domain/feature refusals in the differential probes are not successful workflow evidence. Other pre-existing feature gates are enabled only in disposable tests where their client flow requires them.

Compatibility defect: the enabled resolver discarded an ordinary `VERIFIED_MEMBER` branch assignment. `/profile/me` lost ordinary branch metadata and valid local branch posts were refused. The resolver now retains only an assignment matching the selected person's current branch in the selected family. The content transaction takes the same live role snapshot and locks the local person; removal or a branch change cannot reuse a stale assignment. No administrator role is inferred. Disabled authentication never enters the changed resolver, and disabled content checks still return before SQL. The focused regression failed on the unchanged server with enabled `roleAssignments: []`, while its disabled control passed.

`several-privacy-neighbours.integration.spec.ts` adds both-direction counterfactual volume checks for list totals, pagination, search, inbox unread and chat unread; read-all isolation; shared-account local exports and membership secrecy; ordinary local versus foreign branch checks; and dispatcher source reloading despite a false source label, an ambient foreign job and a stale foreign recipient snapshot. Account-private direct messages remain an explicit exception. Existing no-request recurrence/birthday/remembrance and source-recipient revocation suites supply scheduled-job coverage.

## M4 decision: transaction-local RLS (assessment only; at most one page)

**Present guarantee.** With the switch on, the live membership resolver selects one place. Family SQL predicates constrain rows before pagination, counts and writes; source-family jobs establish their own context. Content transactions lock membership, local person and relevant role rows and reject stale authority. Separate checks enforce branches, circles, consent and private media. These are application guarantees on covered paths, not a database-wide guarantee: an omitted predicate, an unscoped raw query or a new worker can still violate them. Off paths retain legacy SQL. The matrix does not prove every future query safe.

**What RLS adds.** Policies on posts, events and family texts can reject accidental cross-family reads/writes independently of query predicates (`USING` and `WITH CHECK`), including missing-context refusal and a narrow explicit system-content policy. One shared database login cannot identify the HTTP account: the application must still set validated account/family context on the same checked-out connection. Session settings are not protection against a compromised login that can set them. Owners normally bypass RLS; `FORCE ROW LEVEL SECURITY` does not constrain superusers or `BYPASSRLS`. M4 therefore needs a non-owner, non-superuser, no-BYPASSRLS runtime role and separate migration authority. No live role privileges were inspected or changed. Names, media URLs, circles and connection consent still need application checks.

**Cost with the supplied pool of four and ~60 ms per sequential database question.** Put both context values in one `SELECT set_config(...,true),set_config(...,true)` inside a transaction. An existing `BEGIN → query → COMMIT` becomes four questions instead of three: **+1, about 60 ms**. An autocommit lookup becomes `BEGIN → context → query → COMMIT`: **4 instead of 1, +3, about 180 ms**. A separate `SET LOCAL ROLE` adds another question (~60 ms) if required; using the correctly restricted runtime login avoids that per-transaction step. Policies themselves add database execution/planning work, not a network question. Pool slots stay checked out throughout: four serial 240 ms lookups have an ideal ceiling near 17/s versus 67/s at 60 ms, before contention or query work. This is arithmetic, not a benchmark; grouping related queries amortizes setup. The separate lazy journal pool is not extra capacity for scoped request transactions.

**Recommendation.** Keep the switch and RLS off now. Retain SQL scoping and prepare a separately reviewed M4 migration plus connection-pinned transaction adapter before activation. Use one restricted runtime login, one combined context question per transaction and transaction-local settings that expire on commit/rollback; never rely on resetting a session setting after release. Require four-connection reuse, absent-context, rollback/error, worker, system-row and owner/bypass tests, plus remote latency/load measurements. Do not create an aggregate bypass or claim policy protection under the current unverified role. This assessment installs no policy, migration, role or setting.

## Validation

**29 December remainder, branch `agent/SEVERAL`, base `2e4a86ca`, no new commit.** All required runs used `~/.cache/kft-heavy.sh` serially; integration runs used `API_DIR=… ~/.cache/kft-pg/dbtest.sh` with one worker. Final integration batches: 12 files/72 tests, 15 files/350 tests, 4 files/60 tests — **31 files, 482 passed**. Targeted units plus all five architecture files: **35 files, 245 passed**. Normal and strict TypeScript checks and `git diff --check` pass. The new release spec has 230 tests (223 source-derived route probes plus mapping and positive workflows); the neighbour spec has 12, for **242 new tests**. The unchanged-server focused regression had one enabled failure and one passing disabled control; the broader original probe also demonstrated local branch POST changing from 201 off to 403 on. Forward runs pass. The ordinary HTTP budget remains 12 off/13 on; this fix adds no round trip. Off snapshots and byte-for-byte profile comparisons pass. No architecture baseline was rewritten.

Shared callers reviewed: `readFamilyContext` → `JwtStrategy`; `lockContentActor` → `CommunityService`, `CalendarService`, `ContentReportsService`, `EventPhotosService`, `ChatService`, `ChatAttachmentsService`, `CulturalContentService`. Their targeted resolver/content, auth, community, calendar/reporting, photo, chat/attachment and cultural caller suites passed, including the no-request scheduled-job suite. Production changes in this remainder are only `src/modules/auth/family-context.ts` and `src/common/family/content-actor.ts`. Added files are the two integration specs, release JSON fixture, inventory script and generated request document; this report was updated. No shared application module, manifest, lockfile, feature configuration or migration changed; migrations through 171 are untouched. The pre-existing unrelated untracked cache directory was left alone.

Not performed: APK/device execution, every stateful dynamic client workflow, the entire earlier 48-file HTTP matrix or the entire repository unit suite. Source templates and differential refusals are not a claim that every gated business workflow completed successfully. No outstanding failure remains in the executed checks. RLS implementation, role changes, pool enforcement tests and activation are deliberately deferred by the M4 assessment above. No commit, push, deployment or activation was performed. The older matrix table below is retained as historical validation, not a claim that it was rerun in this remainder.

Final normal and strict typechecks pass; `git diff --check` passes. Compatibility/validation/architecture run: 9 files, 31 tests passed. Updated `several-privacy-released-bodies.spec.ts` controller checks: 2 tests passed; `several-privacy-validation.spec.ts`: 4 tests passed. The integration table totals 1,187 passing tests across 48 files. The prior caller run had 18 passing files and one wording assertion; after preserving its prefix, that authority file passes. Latest authority/notification/control caller run: 4 files, 26 tests passed. No architecture baseline was refreshed. Commit `9cdc1fda` is retained; its corrected link-review tests were not reverted.

The table records each file's latest passing run, replacing intermediate failures. Results came from serial runs through `~/.cache/kft-heavy.sh` and the requested disposable PostgreSQL harness.

| Integration file (`services/api/test/`) | Tests | Seconds | Result |
|---|---:|---:|---|
| `several-privacy-admin-00.integration.spec.ts` | 71 | 9.303 | PASS |
| `several-privacy-admin-01.integration.spec.ts` | 71 | 9.530 | PASS |
| `several-privacy-admin-02.integration.spec.ts` | 71 | 9.648 | PASS |
| `several-privacy-admin-03.integration.spec.ts` | 71 | 9.657 | PASS |
| `several-privacy-admin-04.integration.spec.ts` | 70 | 9.461 | PASS |
| `several-privacy-admin-05.integration.spec.ts` | 70 | 9.751 | PASS |
| `several-privacy-admin-06.integration.spec.ts` | 70 | 9.533 | PASS |
| `several-privacy-admin-07.integration.spec.ts` | 70 | 9.635 | PASS |
| `several-privacy-auth-regression.integration.spec.ts` | 6 | 7.608 | PASS |
| `several-privacy-controls.integration.spec.ts` | 3 | 8.360 | PASS |
| `several-privacy-ledger.integration.spec.ts` | 2 | 7.889 | PASS |
| `several-privacy-media-regression.integration.spec.ts` | 6 | 8.786 | PASS |
| `several-privacy-off-profile.integration.spec.ts` | 2 | 7.997 | PASS |
| `several-privacy-profile-regression.integration.spec.ts` | 4 | 7.695 | PASS |
| `several-privacy-read-00.integration.spec.ts` | 20 | 14.485 | PASS |
| `several-privacy-read-01.integration.spec.ts` | 20 | 13.961 | PASS |
| `several-privacy-read-02.integration.spec.ts` | 19 | 14.728 | PASS |
| `several-privacy-read-03.integration.spec.ts` | 19 | 15.189 | PASS |
| `several-privacy-read-04.integration.spec.ts` | 19 | 14.829 | PASS |
| `several-privacy-read-05.integration.spec.ts` | 19 | 13.917 | PASS |
| `several-privacy-read-06.integration.spec.ts` | 19 | 13.239 | PASS |
| `several-privacy-read-07.integration.spec.ts` | 19 | 12.448 | PASS |
| `several-privacy-read-08.integration.spec.ts` | 19 | 12.854 | PASS |
| `several-privacy-read-09.integration.spec.ts` | 19 | 12.967 | PASS |
| `several-privacy-read-10.integration.spec.ts` | 19 | 13.646 | PASS |
| `several-privacy-read-11.integration.spec.ts` | 19 | 14.478 | PASS |
| `several-privacy-receipt-regression.integration.spec.ts` | 2 | 8.061 | PASS |
| `several-privacy-released-profile-bodies.integration.spec.ts` | 2 | 7.797 | PASS |
| `several-privacy-write-00.integration.spec.ts` | 19 | 25.874 | PASS |
| `several-privacy-write-01.integration.spec.ts` | 19 | 24.564 | PASS |
| `several-privacy-write-02.integration.spec.ts` | 19 | 27.771 | PASS |
| `several-privacy-write-03.integration.spec.ts` | 19 | 23.348 | PASS |
| `several-privacy-write-04.integration.spec.ts` | 19 | 25.673 | PASS |
| `several-privacy-write-05.integration.spec.ts` | 19 | 26.095 | PASS |
| `several-privacy-write-06.integration.spec.ts` | 18 | 23.428 | PASS |
| `several-privacy-write-07.integration.spec.ts` | 18 | 22.434 | PASS |
| `several-privacy-write-08.integration.spec.ts` | 18 | 22.783 | PASS |
| `several-privacy-write-09.integration.spec.ts` | 18 | 23.479 | PASS |
| `several-privacy-write-10.integration.spec.ts` | 18 | 23.617 | PASS |
| `several-privacy-write-11.integration.spec.ts` | 18 | 24.208 | PASS |
| `several-privacy-write-12.integration.spec.ts` | 18 | 21.805 | PASS |
| `several-privacy-write-13.integration.spec.ts` | 18 | 22.377 | PASS |
| `several-privacy-write-14.integration.spec.ts` | 18 | 24.131 | PASS |
| `several-privacy-write-15.integration.spec.ts` | 18 | 24.145 | PASS |
| `several-privacy-write-16.integration.spec.ts` | 18 | 21.159 | PASS |
| `several-privacy-write-17.integration.spec.ts` | 18 | 22.118 | PASS |
| `several-privacy-write-18.integration.spec.ts` | 18 | 20.488 | PASS |
| `several-privacy-write-19.integration.spec.ts` | 18 | 23.048 | PASS |

## Earlier R12 notes retained for context

These pre-existing notes concern wider R12 work, not unfinished work in this HTTP matrix task.

> # SEVERAL R12 — in progress
> 
> Branch agent/SEVERAL, baseline 608075ab. No commit, push, activation or migration. Migrations through 171 remain unchanged.
> 
> The interrupted R10/R11 neighbour checks are running serially; results are recorded in /tmp/kft-r12-results/neighbours and individual logs.
> 
> Compatibility finding: the current resolver explicitly refuses every unscoped multi-place write (family-context.ts), even when a valid immutable legacy pin exists. The technical plan requires that refusal, whereas the new instruction requires released apps 50–56 to keep everyday operations working in the clear first family. The new instruction takes precedence; this needs regression coverage before changing the resolver. Reads already resolve the immutable pin, never another available family after the pin ends.
> 
> RLS is not implemented. The M4 role requirement is a non-owner, non-superuser without BYPASSRLS; owner-role tests must demonstrate effective enforcement rather than relying on ordinary owner-bypassed policies. No claim of measured cost or pool safety is made yet.
> 
> Not complete: per-site legacy workflow audit/fixes, runtime route inventory and full privacy matrix, measured RLS decision, released-client compatibility tests, final validation. Keep FAMILY_SEVERAL_ENABLED off. No R17 approval is implied.
