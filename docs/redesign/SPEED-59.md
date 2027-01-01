# SPEED-59: request round trips

Branch: `agent/SEVERAL`. No commit, push, dependency change or migration.

Measurements use real PostgreSQL, the application module graph and the production request deadline middleware. They count **physical SQL statements**, including authentication, SET/RESET and BEGIN/COMMIT, rather than counting repository calls. Connection startup parameters are not SQL statements. The fixture has one fictional linked member, one published post and one hosted event, no private branches, no direct conversations, and the several-families switch both off and on with backfills ready. Counts are warm connection counts. A connection returning from an unbounded background job needs one extra SET before its next ordinary request; no SET/RESET pair surrounds every query anymore.

The baseline was executed with the original source at `c1f7f498`. The request implementations and deadline code are identical to released `e610655d`; the intervening changes add the background backfill readiness gate and socket handling. The fixture explicitly makes backfills ready. These are reproducible statement budgets, **not measured production latency improvements**.

| Request | Before, off | After, off | Before, on | After, on |
| --- | ---: | ---: | ---: | ---: |
| GET /calendar/events | 45 | 10 | 48 | 10 |
| GET /families/mine | 24 | 5 | 25 | 6 |
| GET /community/posts | 36 | 8 | 39 | 8 |
| GET /profile/me | 30 | 4 | 36 | 5 |
| GET /auth/mfa/status | 21 | 1 | 21 | 1 |
| GET /chat/conversations | 21 | 3 | 24 | 3 |
| GET /capabilities | 18 | 2 cold / 1 warm | 21 | 2 warm / 3 cold |
| GET /fictional-missing (404) | 0 | 0 | 0 | 0 |
| POST /auth/email/password/login | 30 | 18 | 30 | 18 |

The counts depend on returned content and enabled features: more events, direct chats, enrolled MFA, private branches, minor enforcement and cohort rollouts can add statements. In the measured sequence, capabilities loads its five-second BS-switch snapshot on the first off request and reuses it for the on request. The test also pins a repeated warm capabilities request at one statement off and two on. An uncached switch read adds one statement. Login counts cover successful password login, unchanged scrypt verification, durable audit delivery and session creation. Redis operations are not PostgreSQL statements; the production public-auth ingress guard additionally performs its existing Redis admission check (the test environment bypasses that guard).

## Changes and invariants

- PostgreSQL receives the existing 15-second request deadline at connection startup. A connection switches modes when used by a long job; explicit timeout changes invalidate its tracked mode. Long jobs and the journal keep their unbounded server deadline. Pool size is unchanged. A request-local semaphore caps simultaneous main-pool connections at two, including transactions.
- One fresh sign-in statement reads account, session, roles, authenticator factor, half-approved state and private-branch presence. Where required, it embeds the **same** canonical family-context SQL, including its photo initialization and personal-chat proof. No session, authority, membership or privacy answer is stored across HTTP requests. JSON timestamps are converted back to the Date values returned by ordinary pg queries.
- The authenticated actor's WeakMap entry supplies the already-read account/roles to profile and session/factor to MFA status without changing the actor's serialized shape. GET-only privacy-read deduplication is scoped to account and selected family; each new request recomputes its state.
- `/families/mine` gets its app-role indicator in the same statement as family-start eligibility. Calendar inbox/reminder catch-up and independent capabilities reads start together; the request connection cap also covers existing profile/event fan-out.
- Only the BS conversion switch has a five-second process-local, single-flight cache. Transactional gate reads bypass it; successful local setting updates invalidate it; failed loads are retried. Visibility reach and cohort membership are not cached. No feature is enabled by this change. Password hashing parameters and verification are unchanged.

## Regression evidence and reproducibility

`test/speed-59.integration.spec.ts` records physical statements at pool acquire/release, pins both switch states, checks at most two simultaneous connections, and compares serialized bodies with snapshots captured from the original code. The opaque `placeVersion` hashes randomly seeded database rows: its bytes are checked against the unchanged live SQL projection in each database, then only that value is normalized for the cross-database snapshot. Credentials are never snapshotted. The original code **fails the statement-budget assertion**; it also exceeded the two-connection limit in a separate baseline run. Snapshot bodies cover populated calendar/community/profile responses and successful login's non-secret fields.

`test/speed-59.spec.ts` covers connection admission, request isolation, fresh single-statement sign-in reads, timestamp conversion, half-approved refusals, MFA reuse, switch expiry, concurrent load sharing, transactional bypass and failed-load retry. Existing settings tests cover server deadlines, long-job RESET behavior, journal defaults and explicit timeout changes.

Run database tests through the builder harness, with `API_DIR` pointing to this folder's `services/api`; run typechecks and affected unit/architecture suites through `~/.cache/kft-heavy.sh`. No full suite was run, as required by the builder rules.

## Verification and hand-off

- Story: SPEED-59. Branch: `agent/SEVERAL`. Commit SHA: none, as requested.
- Standard TypeScript check and `tsconfig.strict.json`: passed. Architecture ratchets: passed without refreshing baselines. `git diff --check`: passed.
- Final unit/architecture runs: 22 suites, 154 tests passed (20 suites / 133 tests, then password authentication/crypto: 2 suites / 21 tests).
- Latest results across 14 distinct PostgreSQL integration suites: passed. These cover SPEED-59, request deadlines, BS gate and settings updates, auth hardening, private-branch walls, released profile serialization, profile onboarding, account birth dates, profile/calendar, calendar late claimers, minor defaults, scoped family content, and password authentication. The final SPEED-59 run passed all four cases, including warm capabilities budgets, backdated role ordering, ended membership/invalid ownership and suspension/revocation/deletion.
- Baseline regression: the original code failed the pinned statement counts; a separate original-code run also exceeded the two-connection budget. Final response snapshots match original responses with only database-specific place-version normalization described above.
- Two fixture issues were corrected during verification: ended memberships must clear their person, and the existing scoped-content fixture must explicitly mark the newly introduced backfills-readiness gate ready. The latter is a test-only flag; production defaults remain unchanged.
- No install, dependency change, migration, commit or push. Live Singapore/Mumbai latency was not remeasured; sockets and the full suite were outside the requested checks. The pre-existing untracked Windows-style package-store directory was left untouched.

Changed files (relative to the repository root):

- `docs/redesign/SPEED-59.md`
- `services/api/src/database/database.service.ts`
- `services/api/src/database/repositories/branch-wall.ts`
- `services/api/src/database/request-query-budget.ts`
- `services/api/src/modules/application-settings/application-settings.service.ts`
- `services/api/src/modules/auth/family-context.ts`
- `services/api/src/modules/auth/guards/jwt.strategy.ts`
- `services/api/src/modules/auth/half-approved-wall.ts`
- `services/api/src/modules/auth/index.ts`
- `services/api/src/modules/auth/mfa.controller.ts`
- `services/api/src/modules/auth/request-signin.ts`
- `services/api/src/modules/calendar/calendar.service.ts`
- `services/api/src/modules/capabilities/capabilities.controller.ts`
- `services/api/src/modules/families/families.service.ts`
- `services/api/src/modules/profile/profile.controller.ts`
- `services/api/src/modules/profile/profile.service.ts`
- `services/api/test/fixtures/speed-59-bodies.json`
- `services/api/test/fixtures/speed-59-counts.json`
- `services/api/test/settings-database.integration.spec.ts`
- `services/api/test/settings-database.spec.ts`
- `services/api/test/several-family-content.integration.spec.ts`
- `services/api/test/several-family-jwt.spec.ts`
- `services/api/test/speed-59.integration.spec.ts`
- `services/api/test/speed-59.spec.ts`
- `services/api/test/support/privacy-app.ts`
