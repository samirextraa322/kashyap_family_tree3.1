# SPEED-60: notifications, password login and calendar catch-up

Working tree: `agent/SEVERAL`, released base `0d57f02a`; no commit. Source inspection and unit tests only. The supplied server medians (six requests) are notifications 1.34 s, calendar 0.80 s and password login 3.3 s. No new server latency, query-plan or physical-count measurements are claimed. No cross-request cache, authority reuse extension, feature enablement, hash-strength change or connection-limit change.

## Notifications: statement order and dependencies

This is a conditional source inventory, not a fabricated trace of the server's private inbox. The server's notice mix was not supplied. SQL inside an EXISTS, LATERAL subquery or CTE is part of its containing physical statement, not another round trip. Each new physical connection can additionally require the existing deadline SET; the budgets below assume warmed ordinary connections. The existing limiter admits at most two connections for the whole request.

| Phase | Statements in issue order within that lane | What must finish first |
| --- | --- | --- |
| A | Fresh combined sign-in SELECT: account/session/roles/factor/half-approval/private-branch presence and canonical family context when enabled | Request authentication |
| B1 | Direct-chat `WITH selected` SELECT: conversations and current participant eligibility; repeats by 500 conversations; optional branch-wall expansion below | A |
| B2 | Post-answer SELECT, including live reactions/comments, roles, membership, blocks and private-branch presence; optional branch-wall expansion; for restricted audiences, verified reader Person SELECT then circles `viewersOf` reads below | A |
| B3 | `branchHidden`: optional private-branch EXISTS, then branch-wall expansion if private branches exist | A |
| B4 | Late-claimer `WITH actor,candidates,inserted_nr ... INSERT notification_inbox`: recipient and inbox insertion are one atomic statement, suppressing push | A |
| C1 | Inbox page SELECT, with visible-row filtering, chat partition/window counts, current event/RSVP/broadcast/birthday/remembrance/subject projection | All B lanes, including durable catch-up |
| C2 | Unread distinct-chat/notice count SELECT with the same visibility predicates | All B lanes |
| D1 | One `memberNames` SELECT for the union of event/RSVP actors and direct-chat senders; no SQL for an empty union | C1/C2 |
| D2 | One event-detail SELECT for all updated/cancelled events on the bounded page, with ordered revision JSON and current event version; no SQL for an empty set | C1/C2 |
| D3 | Request/claim notice SELECT; optional remembrance-name expansion for the requester's selected relatives | C1/C2 |
| D4 | Relative-joined notice/name SELECT; optional circles `forPerson` then branch-wall reads | C1/C2 |
| D5 | Asking-notice SELECT; settled notices stop there; open confirmation/reviewer paths retain their original authority reads and transactions, described below | C1/C2 |
| E | Remembrance-name expansion for page subjects plus Person IDs discovered by D3 | All D lanes (D3 supplies IDs) |

B1–B4 start together, C1/C2 start together, D1–D5 now start together, under the same two-connection FIFO limiter. There is no asserted total order between independent lanes; queries queued for a connection still wait their turn. E's request-ID dependency is real and remains awaited. Formerly D1, every D2 event (one event SELECT plus a revision SELECT for updates), sender names, D3, E, D4 and D5 were all awaited in series. Now sender and actor names share one query, and D2 costs one query for up to 50 notices instead of up to 100 sequential queries. Output order is still page order; the same text formatter and prior-invitation rule render revisions.

A warm empty/common inbox has six statements if B3 can use the freshly read private-branch absence, seven if it needs an EXISTS after invalidation. The integration test uses an honest upper budget of seven, rather than claiming a new measured count. With no optional privacy/relationship/reviewer expansion, A + the two connection-limited B waves + C + one D wave gives at most five network waves when D has at most two SQL reads. Empty D needs four. At 60 ms this is about 240–300 ms of network wait, **excluding SQL execution**, admission/Redis/CPU and cold SETs. Rich relationship/reviewer pages can exceed five; no universal five-wave claim is made by skipping their live permission checks. All current authority and privacy checks remain per request.

Conditional expansions (each arrow means an awaited dependency; empty inputs short-circuit):

- Branch wall: private EXISTS if not already freshly known → canonical recursive hidden-Person/account SELECT → connected-household graph SELECT → optional connected-account SELECT. The current request-local invalidation/reuse rules decide whether an identical read is repeated; writes still invalidate them.
- Circles `forPerson`: fresh family-reach settings SELECT → viewer-links recursive SELECT → Person/minor/privacy subjects SELECT. `viewersOf`: reach settings SELECT → subject/minor/privacy SELECT → around-Person graph SELECT (or all links for line visibility). These use only verified relationships for access.
- Remembrance names: reader's current Person SELECT → circles `forPerson` above → branch wall above → ordered names SELECT for the permitted intersection. D3 and E retain their separate current checks; no cross-request or persistent name snapshot was added.
- Request/claim text: one notice/outbox/change-request/claim SELECT → remembrance-name expansion for the requester's named relatives. E follows because request rendering discovers additional Person IDs.
- Relative joined: one notice/invite/Person/name SELECT → circles `forPerson` when needed for a sibling → branch wall when rows exist.
- Asking notices: one notice/outbox/request/invite SELECT; settled rows need no more. Each open admin addition retains `BEGIN` → canonical `additionReviewers` authority query/branch checks → current change-request SELECT → requester-name SELECT → `FamilyAddService.canSee` live family/visibility checks → permitted target-name SELECT → `COMMIT` (or `ROLLBACK` on failure). Open member confirmations still call `FamilyAddService.toConfirm` with its current membership, target visibility, graph/minor and name checks. These existing content-dependent workflows are not replaced with a guessed recipient list. Their own transaction writes/locks stay ordered.

SQL work matters beyond statement counts. Migration 015 already indexes inbox `(recipient_user_id, created_at DESC, id DESC)`; migration 170 adds the family lookup. Another duplicate inbox index would not remove its required visibility/window work. The late-claimer query joins outbox by `entity_type='CALENDAR_EVENT'`, `entity_id=e.id::text` and created/updated action, then checks JSON version and chooses its announcement. Existing outbox indexes were for status, family or delivery, not this lookup. Migration **176** adds a partial `(entity_id, created_at DESC, id DESC)` index for these two calendar actions. This narrows candidate lookup; no unrun EXPLAIN or timing is claimed. The detail batch also bounds application/database round trips instead of serializing revision history per notice. Visibility checks, inbox catch-up and exact unread count are needed for this answer; they are not fire-and-forgotten.

## Login: all 18 statements, strength and floor

The existing Redis public-ingress admission, per-email attempt INCR/TTL, successful-attempt DEL, rejection behavior and ordering remain unchanged. There is exactly one scrypt verification for both real and missing accounts, using the real or dummy hash: N=32768, r=8, p=3, 32-byte key, 16-byte salt, 64 MiB maxmem. Invitation eligibility already runs alongside verification after identity lookup; it is a further PostgreSQL SELECT when enforced, and adds `max(KDF, invitation-read)` time, not their sum. No extra database connection is held during hashing.

The released successful fixture's physical sequence (ordinary warm connections, existing roles, no pending deletion) is:

1. Email identity/account usability SELECT.
2. Current full account SELECT **after** password and invitation acceptance.
3. Current roles SELECT (default-role INSERT remains conditional).
4. BEGIN session transaction.
5. Account deletion-state SELECT FOR UPDATE.
6. Session INSERT.
7. Durable LOGIN audit intent INSERT.
8. COMMIT session transaction.
9. BEGIN audit-delivery transaction.
10. Outbox row SELECT FOR UPDATE/status recheck.
11. Audit-log outbox-ID idempotency SELECT (migration 003 already indexes it).
12. Audit-chain advisory transaction lock SELECT.
13. Latest chain-head SELECT (migration 122 already indexes its exact order).
14. IP normalization `SELECT host($1::inet)`.
15. Hash-chained audit-log INSERT.
16. Outbox PROCESSED UPDATE.
17. COMMIT audit transaction.
18. Durable PASSWORD_LOGIN_SUCCEEDED intent INSERT, then return credentials.

Only 13/14 are combined: one SELECT returns the chain head and normalized IP. An anchor LEFT JOIN preserves IP normalization for an empty chain. The statement remains **after** the advisory lock, in a new statement snapshot: combining the lock and head read would risk seeing an old head after waiting for another writer. Record hashing still uses the same normalized IP, predecessor, canonical JSON, ordering and insert parameters. No audit write, idempotency check, lock, session commit, lockout reset or failure handling moved. Audit delivery still finishes or durably records its existing failure outcome before the password-success intent. Nothing is deferred past the response.

Expected fixture budget: **18 → 17** for both switch states, updated in `test/fixtures/speed-59-counts.json`; this is a source-derived expectation awaiting the manager's database run. Missing IP costs the same three append statements as before. Pending deletion, default role, failed audit delivery and enforced invites still add their original conditional work. With 60 ms per round trip, the successful warm baseline's network floor changes from 1.08 s to **1.02 s + KDF time**, plus SQL execution, Redis, scheduling and response overhead. More exactly use `1.02 s + max(KDF time, invitation-read time)` when that extra read is enabled. The supplied 3.3 s median cannot prove that all the other 2.22 s is password hashing; server KDF/SQL/Redis timing is needed to separate it. A 60 ms saving is the plausible round-trip saving here, not a promise of subsecond password login.

## Calendar catch-up must remain awaited

`listEvents` currently awaits two lanes before selecting events: inbox catch-up (one atomic CTE/INSERT) and reminders (event-day INSERT → offset INSERT). These are three write statements, with at most two simultaneous connections; the offset write follows the day write. The remaining calendar reads and all feature gates are untouched. Its fixture budget remains **11**, not an invented lower value.

There is no durable job recording this particular GET's unfinished catch-up before returning. Offset insertion explicitly requires `starts_at - offset > NOW()`, and early reminder edges have similar cutoff predicates. Counterexample: return success, sleep/fail before inserting an offset due moments later, wake after it is due. A later catch-up skips it. Existing conflict keys prevent duplicate writes but cannot recover a reminder that was never durably recorded before the cutoff. A background sweep does not prove recovery across sleep beyond the cutoff. Therefore fire-and-forget is unsafe; no after-response task was added. The index can help inbox catch-up without weakening reminder durability. Existing synchronous failure/partial-success retry behavior is preserved, not represented as a new exactly-once guarantee.

## Verification and hand-off

Shared-behavior caller inventory: audit append is used by outbox delivery, authenticator enrollment/recovery, and role assignment/revocation; chain-head reads also serve integrity verification. Existing `eventChanges` serves event-page detail and legacy notice rendering; the added batch is consumed by inbox list. Migration initialization is used at application startup and by background workers. Caller unit suites and architecture checks are included below; database caller suites are named for the manager.

`test/speed-60.spec.ts` includes bounded-name batching/independent-lane settlement, a full 50-notice update page, null/non-null IP chain append, concurrent-migration interruption/retry/ledger ordering, and batched/legacy revision text equivalence including a viewer not invited to the prior version. Replacing only inbox/audit/migration production sources with released HEAD reproduces **five failures / one pass**: two name queries, 102 vs 3 page/detail queries, separate chain/IP reads, and concurrent DDL inside BEGIN. Sources were restored in finally. The remaining parity test exercises the new batch against the retained legacy renderer. No response snapshots were regenerated.

Manager database runs (not executed here): `test/speed-59.integration.spec.ts` (17-statement login expectation; added exact empty-notifications bytes/≤7 physical warm statements/≤2 connections for both switches), `test/migration-176.integration.spec.ts` (valid index/down/rebuild), `test/migration-concurrency.integration.spec.ts`, `test/calendar-event-view.integration.spec.ts` (added PostgreSQL JSON-batch/legacy byte comparison), `test/notification-inbox.integration.spec.ts`, `test/calendar-late-claimer.integration.spec.ts`, `test/password-auth.integration.spec.ts`, `test/audit-chain.integration.spec.ts`, `test/audit-delivery.integration.spec.ts`, `test/audit-recovery.integration.spec.ts`, `test/refresh-audit.integration.spec.ts`, `test/auth.integration.spec.ts`, `test/auth-m2-hardening.integration.spec.ts`, `test/session-management.integration.spec.ts`, `test/genealogy-m3.integration.spec.ts`.

Migration 176 alone runs as autocommit concurrent DROP (only an unrecorded prior attempt), concurrent CREATE, then schema ledger INSERT, still under the existing session migration lock. Interrupted/invalid builds can retry without accepting an invalid index or recording premature success. Other migrations keep their transactions. Its down file also requires autocommit; do not wrap it in BEGIN. PostgreSQL's concurrent index build allows ordinary reads/writes while it waits/builds; it still consumes I/O and can wait for long transactions. The memory-only runner uses ordinary index syntax. No applied migration was edited.

Final verification: **27 targeted unit/architecture suites, 241 tests passed** through `~/.cache/kft-heavy.sh` with one Jest worker. This includes all seven architecture suites, SPEED-59/60, audit chain/delivery, auth/password/MFA, inbox text/family/target/analytics, process role, shared off-parity and the calendar caller suites. API `tsc --noEmit -p tsconfig.json` passed after all production and integration-test edits; `git diff --check` passed. No database tests, server access, installs, containers, full suite, commits or pushes. Database payload parity, actual physical counts, production latency and planner benefit remain for the manager. The pre-existing untracked Windows-style package-store directory was untouched.

Changed files (all paths relative to this folder):

- `database/migrations/176_calendar_notice_lookup.sql`
- `database/migrations/176_calendar_notice_lookup.down.sql`
- `docs/redesign/SPEED-60.md`
- `services/api/src/database/migration.service.ts`
- `services/api/src/database/repositories/audit.repository.ts`
- `services/api/src/modules/calendar/calendar-event-view.ts`
- `services/api/src/modules/calendar/index.ts`
- `services/api/src/modules/notifications/notification-inbox.service.ts`
- `services/api/test/calendar-event-view.integration.spec.ts`
- `services/api/test/fixtures/speed-59-counts.json`
- `services/api/test/speed-59.integration.spec.ts`
- `services/api/test/migration-176.integration.spec.ts`
- `services/api/test/speed-60.spec.ts`

No `app.module.ts`, package, lockfile, CI or architecture baseline changes. Story SPEED-60, branch `agent/SEVERAL`; released base `0d57f02a`, no new commit SHA (requested uncommitted hand-off).
