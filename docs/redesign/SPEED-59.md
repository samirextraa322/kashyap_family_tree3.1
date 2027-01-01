# SPEED-59: request round trips

Branch: `agent/SEVERAL`. No commit, push, dependency change or migration.

The table below records the builder’s measurements at `74e13b14`, before this review; it is historical, not a measurement of the corrected tree. The manager’s database harness will supply measurements for the corrected tree; this follow-up runs unit tests and typecheck only. Measurements use real PostgreSQL, the application module graph and the production request deadline middleware. They count **physical SQL statements**, including authentication, SET/RESET and BEGIN/COMMIT, rather than counting repository calls. Connection startup parameters were not SQL statements in that version. The corrected version sends no statement-timeout startup parameter and counts its first-checkout SET as SQL. The fixture has one fictional linked member, one published post and one hosted event, no private branches, no direct conversations, and the several-families switch both off and on with backfills ready. Counts are warm connection counts. A connection returning from a background job using the server default needs one extra SET before its next ordinary request; no SET/RESET pair surrounds every query anymore.

The baseline was executed with the original source at `c1f7f498`. The request implementations and deadline code are identical to released `e610655d`; the intervening changes add the background backfill readiness gate and socket handling. The fixture explicitly makes backfills ready. These are reproducible statement budgets, **not measured production latency improvements**.

| Request | Before, off | After, off | Before, on | After, on |
| --- | ---: | ---: | ---: | ---: |
| GET /calendar/events | 45 | 11 | 48 | 11 |
| GET /families/mine | 24 | 5 | 25 | 6 |
| GET /community/posts | 36 | 8 | 39 | 8 |
| GET /profile/me | 30 | 4 | 36 | 5 |
| GET /auth/mfa/status | 21 | 1 | 21 | 1 |
| GET /chat/conversations | 21 | 3 | 24 | 3 |
| GET /capabilities | 18 | 2 cold / 1 warm | 21 | 2 warm / 3 cold |
| GET /fictional-missing (404) | 0 | 0 | 0 | 0 |
| POST /auth/email/password/login | 30 | 18 | 30 | 18 |

The counts depend on returned content and enabled features: more events, direct chats, enrolled MFA, private branches, minor enforcement and cohort rollouts can add statements. In the historical sequence, capabilities reused a five-second BS-switch snapshot. That cache has been removed: every capabilities request reads the switch, including changes made through another server. The corrected warm expectations are two statements off and three on. The on-capabilities fixture expectation is now three. Other fixture numbers remain the prior strict expectations, pending a new database run; privacy invalidation and connection-mode setup may change them. No new measurements are claimed. Login counts cover successful password login, unchanged scrypt verification, durable audit delivery and session creation. Redis operations are not PostgreSQL statements; the production public-auth ingress guard additionally performs its existing Redis admission check (the test environment bypasses that guard).

## Changes and invariants

- The first ordinary checkout explicitly SETs the 15-second deadline and remembers it per physical connection. Warm ordinary checkouts add no statement. Long jobs use RESET to restore the configured server default, including a nonzero default; explicit SET/RESET invalidates the remembered mode. Neither pool sends a statement-timeout startup parameter. The two-connection request cap has a five-second bounded wait with `DATABASE_REQUEST_CONNECTION_TIMEOUT`; finish/close only clears remembered reads, private-branch presence and read-only/sign-in reuse. It does not cancel work or admission: queued work keeps its turn or receives the same five-second timeout, and continuing ordinary request work keeps its 15-second statement limit. Every acquired place is returned on release or acquisition/setup failure.
- One fresh sign-in statement reads account, session, roles, authenticator factor, half-approved state and private-branch presence. Where required, it embeds the **same** canonical family-context SQL, including its photo initialization and personal-chat proof. No session, authority, membership or privacy answer is stored across HTTP requests. JSON timestamps are converted back to the Date values returned by ordinary pg queries.
- The authenticated actor's WeakMap entry supplies the already-read account/roles to profile and session/factor to MFA status without changing the actor's serialized shape. GET-only privacy-read deduplication is scoped to account and selected family; each new request recomputes its state. SQL other than plain SELECT/SHOW conservatively disables reuse and clears privacy reads, remembered private-branch presence, and sign-in reuse for the remainder of that request. This includes BEGIN, WITH statements and GET catch-up writes. SELECT calls to `initialize_family_photo` (which updates persons/accounts), `set_config`, `nextval`, `setval` and `pg_notify` also invalidate reads, including nested calls. WITH classification remains conservative: keyword checks cannot establish the purity of called functions, so even pure WITH reads still invalidate; no reduced count is claimed for them.
- `/families/mine` gets its app-role indicator in the same statement as family-start eligibility. Calendar inbox/reminder catch-up and independent capabilities reads start together; the request connection cap also covers existing profile/event fan-out.
- The BS conversion switch is read fresh, including across two server instances. Failed reads are retried. Visibility reach and cohort membership are not cached. No feature is enabled by this change. Password hashing parameters and verification are unchanged.

## Regression evidence and reproducibility

`test/speed-59.integration.spec.ts` records physical statements at pool acquire/release, pins both switch states, checks at most two simultaneous connections, and compares serialized bodies with snapshots captured from the original code. The opaque `placeVersion` hashes randomly seeded database rows: its bytes are checked against the unchanged live SQL projection in each database, then only that value is normalized for the cross-database snapshot. Credentials are never snapshotted. The original code **fails the statement-budget assertion**; it also exceeded the two-connection limit in a separate baseline run. Snapshot bodies cover populated calendar/community/profile responses and successful login's non-secret fields.

`test/speed-59.spec.ts` covers connection admission, request isolation, fresh single-statement sign-in reads, timestamp conversion, half-approved refusals, MFA reuse, cross-server switch freshness, bounded admission, continued work after finish/close, GET-write invalidation and failed-load retry. Existing settings tests cover server deadlines, long-job RESET behavior, journal defaults and explicit timeout changes.

Run database tests through the builder harness, with `API_DIR` pointing to this folder's `services/api`; run typechecks and affected unit/architecture suites through `~/.cache/kft-heavy.sh`. No full suite was run, as required by the builder rules.

## Review verification and hand-off (2027-01-01)

- Story SPEED-59; reviewed commit `74e13b140dd38ead0ba937ab745390c7573c0484`, branch `agent/SEVERAL`. Review edits are uncommitted, as requested. No push, merge, dependency change or migration.
- Confirmed failures against original SPEED-59 production code: explicit deadline setup and RESET tests fail; nested admission and disconnected-waiter tests time out; two-server switch freshness returns the old value. A separate old-code run covers actual GET SQL-write invalidation. Temporary source substitutions were restored after each run.
- Admission coverage includes two transactions each issuing an outside-transaction query: one acquisition can time out and allow rollback to free the other. The test checks settlement and all physical releases. Existing calendar late-claimer GETs issue WITH/INSERT writes; profile and event fan-out use the same cap. Transactional call paths and their optional client forwarding were inspected; no unrelated transaction rewrites were made.
- Single-statement sign-in still rereads blocked/deleted accounts, revoked/expired sessions, roles, half-approved state, factors and private branches on every validation. Its existing date conversion covers the account/session/role Date fields; the canonical places SQL safely remaps $3 to $4 before $2 to $3. Neither required a speculative change.
- Current unit/architecture results: 15 suites / 133 tests passed, run one file at a time (speed 10, database settings 5, settings review 12, family JWT 6, family context 6, auth service 32, profile privacy 17, privacy engine 20, architecture 25 across seven suites). Final speed/settings reruns pass. The original builder’s reported 154 unit tests and 14 integration suites applied to the reviewed commit, not these edits.
- Standard typecheck reports seven errors in untouched `test/several-feed.spec.ts` (DTO properties). No unrelated types were changed. Strict typecheck passed. Architecture baselines were not rewritten; `git diff --check` passed.
- Database harness was attempted once: its log path was read-only and database connection was denied with EPERM. No alternate route or escalation was attempted. HTTP settings and capabilities tests also encounter denied socket listening. Database parity, physical statement counts, and integration auth/privacy checks remain unverified for these edits. Body snapshots were left untouched; fixture expectations are not presented as newly measured results.
- An additional AST scan for nested calls was denied subprocess spawning; it was not retried or bypassed.
- No whole suite, containers, live-server access or commits. The pre-existing untracked Windows-style package-store directory remains untouched.

Files changed by this review (relative to the repository root):

- `docs/redesign/SPEED-59.md`
- `services/api/src/database/database.service.ts`
- `services/api/src/database/request-query-budget.ts`
- `services/api/src/modules/application-settings/application-settings.service.ts`
- `services/api/src/modules/auth/request-signin.ts`
- `services/api/test/fixtures/speed-59-counts.json`
- `services/api/test/settings-database.spec.ts`
- `services/api/test/speed-59.integration.spec.ts`
- `services/api/test/speed-59.spec.ts`

## Follow-up verification (2027-01-01)

- Kept predecessor corrections; removed the closed-request state, refusal and cancellation. Tests exercise unawaited work after finish/close, a two-step write after disconnect, acquisition already waiting on the pool, and FIFO admission/release after finish/close. Before the production fix, all six lifecycle cases failed with the closed-request error; the SELECT photo-write regression also failed (seven failures total, thirteen passes).
- Pure WITH optimization is deferred because arbitrary SQL functions can write; `initialize_family_photo` is a confirmed example in the existing sign-in CTE. SELECT calls to this writer now explicitly invalidate reads. Existing conservative WITH invalidation still covers DML and FOR UPDATE.
- `test/fixtures/speed-59-counts.json` is unchanged by this follow-up. Its `on /capabilities: 3` is an expectation only, not a fresh measurement. All other numbers retain their historical provenance above; the manager’s script runs database tests and writes measured counts. No database or HTTP socket tests were run in this follow-up.
- Follow-up unit runs: 17 suites passed, 2 failed; 146 tests passed, 7 failed. The final family JWT/context and profile privacy checks passed all 29 tests. Both focused suites pass (20 tests), and all seven architecture suites pass. The seven failures are in unchanged `database-jit.spec.ts` (2 statement/release count expectations) and `database-log-redaction.spec.ts` (5 pool mocks/health expectations); production code was not altered to satisfy their fakes.
- Follow-up standard typecheck reports the same seven DTO-property errors in untouched `test/several-feed.spec.ts:95–101`; no new type errors were reported. `git diff --check` passed. No commit, push, integration run or baseline rewrite.

## Statement-count and operational follow-up (2027-01-01)

- Preserved the existing uncommitted work on `agent/SEVERAL`; no commit. Fixed the seven reproduced startup/privacy failures: a fresh physical connection outside a bounded request needs no RESET, and the mocks now provide a real checkout/release shape. The JIT test asserts the exact three statements (`SHOW jit`, two caller SELECTs) and three releases. Error identity, health recovery, safe logs and result identity remain asserted.
- Calendar needs 11, measured on PostgreSQL: the page first writes its reminders, which forgets every remembered answer, so the server asks once more whether any branch is private. That is wanted.
- Both families routes lost the remembered private-branch answer at BEGIN. For the fixture's MEMBER row, `summaries` calls `branchHidden` and `looksAfterPrivateBranch`; each then repeats the private-branch EXISTS query. Exact transaction-control statements now preserve reads; actual writes still invalidate them. Explicit annotations cover audited pure branch/family-wall CTE calls without treating arbitrary WITH statements as reads.
- Enabled profile's two extra statements reread the user and roles: sign-in's photo initializer had disabled reuse even of the newly fetched sign-in snapshot. Authentication now starts a fresh read snapshot after that statement. Earlier answers are discarded, revision checks prevent older actors from becoming reusable, handler writes still disable reuse, and finish/close prevents reopening a snapshot. The initializer remains classified as a write.
- Measured on PostgreSQL afterwards: calendar 11/11, families 5/6, profile 4/5 (off/on), all others as in the fixture.
- Verification: 18 distinct targeted unit/architecture suites, 144 tests passed; standard API typecheck passed; `git diff --check` passed. The three added regressions were also run with just these production fixes temporarily reversed: all three failed, then passed after restoration. The original seven failures were reproduced before editing. No integration tests, installs, containers, pushes or commits.
- The requested `pnpm exec` attempt failed before Jest with `unable to open database file`; subsequent tests used the builder rules' local Jest executable through the heavy-command wrapper.
- Additional files touched in this follow-up: `src/database/repositories/branch-wall.ts`, `src/modules/auth/family-wall.ts`, `test/database-jit.spec.ts`, `test/database-log-redaction.spec.ts` (all under `services/api`). Other edits extend files already listed above. No shared package/module/CI files changed.
