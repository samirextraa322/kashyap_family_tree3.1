# SEVERAL R1–R3 hand-off

Branch `agent/SEVERAL`; starting HEAD `85c854a9`. No commit, push, merge, deployment or live database changes.

Scope: document 21 steps R1, R2, R3 only. Owner answers P1–P6 and decision 28 govern later implementation: half-approved news/posts/events reads; independent names/photos with a one-time optional copy; one family per post; Home/Events aggregate and other views select one; leave preserves people/posts and requires sole-owner handover; membership in another family grants nothing and is private. No screens or new joining flows are enabled here. Existing waiting policy remains intact.

## Contract and compatibility

`APP_CONFIG.severalFamilies.enabled` reads `FAMILY_SEVERAL_ENABLED`, strictly validates its Boolean spelling and defaults to false. `Capabilities` reserves optional `severalFamilies`; the field remains absent even when the environment flag is true because the feature is incomplete. Existing capabilities JSON and ETag remain unchanged.

With the flag off, JWT validation executes its original authorization path, adds no context fields and makes no extra database calls. With it on, a single live PostgreSQL query reads the canonical active membership, local person, local role assignments, membership version and policy version before the existing walls and guards. Account safety/MFA and privileged-session expiry still use live account authority. JWT role claims never confer authority.

Scoped requests name `params.familyId` (for future `/families/:familyId/...` routes) or use `X-Family-Id` on retained routes. Existing top-level body/query `familyId` values must agree with each other and the route/header. Values must be single UUID strings. The adapter does not add duplicate routes or rewrite controller URLs. `AuthenticatedUser.familyContext` is the typed internal seam, exported through auth's public index.

An old client missing scope reads its valid pinned legacy family. With multiple active places, a missing-scope write is refused with `FAMILY_NOT_CHOSEN`; an ended or unavailable pin never falls through to the other family. One valid pinned place supports old writes. Unknown/non-member selections receive a generic refusal. Explicit account routes (sessions, MFA, account export/delete, capabilities) need no selected place. Existing account-wide exports remain account-wide.

The new immutable `user_accounts.legacy_family_id` is initialized from the original pointer. A database trigger initializes it for later old-client writes but never repins an existing account. Selecting a family changes neither this pin nor `user_accounts.person_id`.

## PostgreSQL operation

1. Keep `FAMILY_SEVERAL_ENABLED` unset/false.
2. Run `scripts/audit-family-places.sql` against the intended database through the approved database connection. It is read-only and emits counts only. Review conflicts before applying the migration. Missing legacy places are expected backfill candidates; claim mismatches can be repaired only when the existing legacy pointer unambiguously owns the person.
3. Apply `database/migrations/166_family_places.sql` using the existing migration runner, which records its checksum and executes the migration transactionally. The migration aborts on contradictory data; it never ends another membership or overwrites another account's claim. This is a single transactional backfill, not a background batch job. Size and schedule the migration against a staging copy before production use.
4. Re-run counts with `SELECT issue, count(*) FROM family_place_audit GROUP BY issue;`. Expected: zero rows.
5. Rollback file: `database/migrations/166_family_places.down.sql`. It refuses multiple active memberships or multiple claimed persons per account. Safe backfilled data is retained; metadata, view, indexes and triggers are removed and the original claim uniqueness is restored.

Migration 166 adds membership/policy versions and two access indexes. It changes global account/person claim uniqueness to one claim per family. Independent release guards serialize on the account row and prohibit second-family claims and memberships. Only disposable test fixtures explicitly set transaction-local `kft.several_family_fixture=on`; application code never sets it. This is a temporary release barrier, independent of the environment flag. A future reviewed migration must replace it before real second places can exist.

## Verification scope

T01/T02/T15 regressions cover the context resolver and JWT adapter with fictional A/B places for the same login: person selection, scoped roles, live revocation, strict selector agreement, legacy pin, ambiguous writes, account-only sessions, flag defaults and unchanged disabled actor. PostgreSQL tests cover the claim/membership barrier, live role/version changes, immutable pin, audit/backfill conflicts, upgrade and rollback refusal. HTTP query measurement compares an ordinary genealogy search with the flag off/on and asserts identical response bytes: 12 versus 13 statements, delta **one**. The disabled adapter adds zero statements.

The original HEAD JWT strategy was temporarily restored for the new adapter tests, then the edited file restored automatically. It returned A's person for a B-scoped request and accepted an ambiguous write: the new regressions failed on the original behavior. The hand-off records final test counts below after validation.

## Deliberately unfinished

R4 and later work: consume the selected place inside the family/branch walls, repositories, profiles/names/photos, tree/circles, all content readers/writers, sockets, jobs, exports and leave/delete flows. Existing walls still use their existing membership rules; this seam is not a claim of complete two-family route isolation. The full T01/T02/T15 end-to-end matrices, fleet/version activation checks, aggregate Home/Events, joining/copy UI, and all screens remain later steps. Do not enable or advertise several-family access based on R1–R3 tests.

Exact next step: review this diff and the migration against staging data with the switch off; then implement R4, beginning with the family/branch walls and canonical person/name/photo readers, using fictional A/B HTTP fixtures. No real second place until all later privacy gates pass.

Shared surface changed: auth public `index.ts` and platform config. No `app.module.ts`, dependencies, lockfile, architecture baselines, mobile or admin changes. The pre-existing untracked `D:\\Jyphra...` cache directory is untouched.

## Files and final checks

Changed/added files:

- `database/migrations/166_family_places.sql`, `database/migrations/166_family_places.down.sql`
- `scripts/audit-family-places.sql`
- `services/api/src/platform/config/app-config.ts`
- `services/api/src/modules/capabilities/capabilities.ts`
- `services/api/src/modules/auth/family-context.ts`
- `services/api/src/modules/auth/guards/jwt.strategy.ts`
- `services/api/src/modules/auth/decorators/current-user.decorator.ts`
- `services/api/src/modules/auth/index.ts`
- `services/api/test/several-family-context.spec.ts`
- `services/api/test/several-family-jwt.spec.ts`
- `services/api/test/several-family-http.integration.spec.ts`
- `services/api/test/migration-166.integration.spec.ts`
- this hand-off document.

Passed: ordinary TypeScript typecheck; strict platform/common typecheck; `git diff --check`; context unit tests (5); JWT adapter unit tests (6); existing app-config tests (13); existing capabilities HTTP/unit tests (4); all six architecture files run individually (24 tests); real PostgreSQL migration 166 tests (2); HTTP query/response comparison (1); merge parts (13); retention (2); account data export (3); schema upgrade/idempotence/full rollback from 096 through 166 (8). The retention filter initially also matched chat-deletion-retention; both passed sequentially, and retention was subsequently rerun by exact file path. HTTP capabilities and database checks required sandbox escalation for local listeners/test services; all were allowed and completed.

All heavy programs ran through the supplied memory wrapper with a single Jest worker/in-band execution. No full test suite, container, installation, Flutter/admin checks, commit or push was run. Test processes exited. Local PostgreSQL/Redis were pre-existing shared test services and were not stopped. No real database was migrated. No external credentials or personal data were printed or written to this report.

Final old-code proof: restoring only the original HEAD JWT strategy produced **4 failed / 2 passed** in the new JWT file: wrong person (T01), inherited branch authority (T02), inherited global authority on the B actor (T02), and accepted ambiguous write (T15). The compatibility/account-session tests passed on both versions. The implementation was restored and all six tests rerun successfully.
