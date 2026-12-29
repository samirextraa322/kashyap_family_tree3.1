# R13 server Home and Events contract

Working implementation on `agent/SEVERAL`, dormant. No rollout, mobile changes, migration, commit or deployment.

## Requests

Both routes require the existing `Authorization: Bearer …` account session. They are account reads: without a selector they enumerate only the caller's live, claimed, unarchived places in active families. Waiting joins, ended places and unavailable accounts grant no access. Family directory data is private to this caller.

`FAMILY_SEVERAL_ENABLED=true` is required. Off or missing returns HTTP 404 with the message `Not Found`, before authentication, matching the other switched-off features. With the switch on, a pure half-approved account receives HTTP 403 `HALF_APPROVED_ACCESS_RESTRICTED` on both routes through the existing authentication wall. No capability or other switch is enabled by this work. Existing routes retain their contracts.

```
GET /me/home?limit=20
GET /me/home?limit=20&datesCursor=…&newsCursor=…&requestsCursor=…
GET /me/events?fromMonth=2027-01&toMonth=2027-02&limit=20
GET /me/events?fromMonth=2027-01&toMonth=2027-02&limit=20&cursor=…
```

`limit` defaults to 20, accepts 1–50, and applies independently to each Home list. `fromMonth` is required for Events; `toMonth` defaults to it. These are **AD** months, `YYYY-MM`, inclusive, from 2000 through 2099, at most twelve months. Month boundaries use Asia/Kathmandu, with an exclusive end at the next month's midnight. Unknown query fields, malformed UUIDs, invalid ranges and invalid/stale cursors return 400.

For one family, send the existing `x-family-id: <family UUID>` header on either route. An unavailable selector returns 403 `FAMILY_CONTEXT_INVALID` with neutral text. It never falls back to another family. Existing single-family endpoints remain available with this header.

## Home response

Types are exported from `@kashyap/contracts` (`several-feed.ts`). All field names below are wire names.

```json
{
  "families": [{
    "id": "11111111-1111-4111-8111-111111111111",
    "nameEnglish": "Fictional Family", "nameNepali": null,
    "pictureUrl": null, "letter": "F",
    "personId": "22222222-2222-4222-8222-222222222222",
    "ownName": "Fictional Member",
    "rights": {"membershipRole": "MEMBER", "roles": ["VERIFIED_MEMBER"], "branchIds": []}
  }],
  "comingDates": {"status": "available", "items": [], "nextCursor": null},
  "news": {"status": "available", "items": [], "nextCursor": null},
  "openRequests": {"status": "available", "items": [], "nextCursor": null},
  "unread": {
    "status": "available",
    "families": [{"familyId": "11111111-1111-4111-8111-111111111111", "notifications": 0, "chat": 0}],
    "notifications": 0, "chat": 0
  },
  "unavailable": []
}
```

The directory includes every eligible family, ordered by UUID; it is never silently truncated. `ownName` comes from that family's Person, not the account's pinned Person. `pictureUrl` is currently null because the family schema has no family-picture field; use `letter` from the stored family name. Do not substitute the app logo. `membershipRole` is `OWNER`, `ADMIN` or `MEMBER`; roles and branch IDs are local to this place. Rights in this response are display hints; writes still resolve current rights in their selected family.

Each item has:

| Field | Format |
| --- | --- |
| `id` | Immutable source UUID, together with `kind` and `familyId` |
| `familyId` | Original source family UUID; preserve it when opening a detail/action |
| `familyName` | Stored English name, otherwise stored Nepali name |
| `kind` | `EVENT`, `BIRTHDAY`, `REMEMBRANCE`, `POST`, `LINK_REQUEST`, `RELATIVE_INVITATION`, `ADDITION_TO_CONFIRM` |
| `date` | Event/request/post UTC instant; birthday/remembrance civil AD `YYYY-MM-DD`; nullable |
| `title` | Stored event/post title, permitted birthday/remembrance Person name, or proposed addition name (English, otherwise Nepali); null for link/invitation summaries |
| `location` | Optional stored event/remembrance location, nullable |
| `dateBs` | Optional original BS value, nullable; never an invented conversion |
| `lifecycleState` | Events: stored lifecycle, including cancelled Events in the month view |
| `content` | Posts: stored text |
| `authorName`, `authorNameNepali`, `authorNameEnglish` | Posts: existing member-name and privacy projection; nullable |

Home dates cover today through thirty days ahead in Nepal. Only explicit event instants, existing eligible exact-AD birthdays and stored remembrance days enter this ordered list. Birthday and remembrance sources retain their independent existing switches. An unconvertible BS/Tithi-only event is not assigned an AD instant or placed into an AD month. No illustration date or ritual rule is used.

Coming dates sort ascending by `(UTC sort instant, kind, familyId, id)`. Civil dates sort at Nepal midnight without presenting that as an organizer's supplied time. News and requests sort descending by the corresponding key. Microseconds are retained in cursors. Two independent events at the same time stay separate.

Each list owns its own opaque cursor. Pass it back in that list's named query parameter; other lists may be ignored by the client during a continuation. Cursors bind account, list, selected-family filter, date window, membership/policy versions and visibility-setting versions. Do not decode, modify, share across tabs/families/accounts, or reuse after a filter change. On 400, refresh that list from its first page. No aggregate response or cursor is cached by the server; responses use `Cache-Control: private, no-store`.

Unread values count currently eligible unread family inbox entries, with `chat` the CHAT subset; do not add chat again to notifications. Account-only direct conversations have no source family and are outside these family counters. Reply-count notices reuse current answer, circle and branch checks. Counts are not fake zeros on an outage.

## Events response

```json
{"families": [], "events": {"status": "available", "items": [], "nextCursor": null}, "unavailable": []}
```

`families` and items have the same schema as Home. Use `events.nextCursor` as `cursor` with unchanged month filters and family header. The month feed includes event, birthday and remembrance sources, ordered ascending by the same key. Detail/action requests must carry the item's family context.

## Failure handling

A list failure produces `{"status":"unavailable","items":[],"nextCursor":null}` and its name in `unavailable`. Keep successful sections on screen and show an unavailable state for the failed section, rather than “nothing here”. A failed unread section is `{"status":"unavailable","families":[],"notifications":null,"chat":null}`. Requests and unread share one statement and are both unavailable if that statement fails. If the directory read fails, all dependent sections are unavailable. Explicitly bounded birthday/reply candidate overflow is unavailable, never a silently truncated count.

## Query budget and shared rules

Nonempty Home uses four sequential data statements, independent of family count: live places plus canonical bounded circle walks and birthday candidates; merged dates; merged news; requests plus unread. Events uses two. Authentication/session/MFA checks are the unchanged shared middleware and are outside this **data-handler** statement count. The tests count every `DatabaseService.query` made by the handler and assert serial execution for 1, 2, 3, 10 and 50 fictional memberships; real PostgreSQL covers one, two and three places. This is not a claim of four total SQL statements including authentication.

Calendar visibility, recurrence, private-branch membership, circle classification and subject consent, birthday policy, community list policy, member names, reply notice eligibility and inbox eligibility use their existing implementations/public policy builders. No cross-family context is synthesized, and every content statement rechecks live source membership before sorting/counting/limiting. Existing indexes from 149/169 cover family feed access; migration 172 now disables database JIT (see current settings below).

## Known remaining scope

The request summary includes participant link requests, the caller's waiting relative invitations, and additions awaiting their confirmation (`ADDITION_TO_CONFIRM`). The addition carries the request UUID, target's source family, proposed name and creation instant. Each family's relative and private-branch review candidates are bounded (100 and 200 respectively) and materialized in the same requests/unread statement. Eligibility precedes the global descending keyset and limit. SQL checks cover verified adult identities, plain proposal shape, relationship and named-person consent, private branches, blocks and account independence, unsent-addition tree checks and visible duplicates. Approved calendar rows supply age projections; unavailable calendar data retains the legacy unknown-age behavior.

The released `/change-requests/to-confirm` route continues using its existing TypeScript checks. Its extracted candidate builders retain exactly the previous SQL text and parameter arrays; frozen SQL fixtures and service-call tests verify this. Aggregate tests compare request IDs with that route in each family, including SQL equivalents of its TypeScript decisions and private-branch review. This closes the previously recorded source gap; the independent JIT acceptance limitation below remains open.

No real 50-family latency/EXPLAIN benchmark or mobile rendering validation is claimed. Full launch benchmarking and P4/P7 display decisions remain rollout work.

## Current verification record (29 December 2026)

All commands ran in this folder, one file at a time through `~/.cache/kft-heavy.sh`, with `NODE_OPTIONS=--max-old-space-size=1400`. Database files used the prescribed `API_DIR` and `~/.cache/kft-pg/dbtest.sh`; local-service sandbox access was needed. Contracts were rebuilt with the installed TypeScript compiler. Nothing was installed.

- Functional/parity/architecture: 13 files, 119 tests passed. Feed unit 10; feed integration 18; feed privacy 3; m4-change-requests 16; family-code-join 33; several-shared-off-parity 14; all seven architecture files 25.
- Normal and strict API typechecks passed. `git diff --check` passed.
- R13-T05, T16, T17 and T20 were run with the previous feed service/controller restored temporarily: all four failed. Current files were restored in `finally`, then the complete current feed integration and unit files passed. The tests cover the exact switch-off message, two-family confirmation parity, ineligible/private/already-answered additions, cursor paging, identity/independence/unsent-addition decisions, bilingual name keys and private-branch reviewers. T15 also verifies the existing half-approved wall on both routes.
- The default speed acceptance run failed its three prerequisites because local PostgreSQL reports `pg_jit_available() = false`; its three policy comparisons passed. This is not an all-green acceptance result.
- Separately, the existing explicit no-JIT diagnostic with all four planner modes and all three statistics states passed 15/15. These timings are diagnostic only and do not prove JIT acceptance.
- No commits, pushes, installs, migrations, rollout switches or deployments were made. No Flutter or mobile change was made.

## CI planner investigation (JIT proof blocked)

CI logs for `3ce894b2` show repeated 45-second Home test timeouts and an Events failure. The local PostgreSQL 16.16 binary accepts `SET jit=on` but reports `pg_jit_available()=false`. No JIT-capable server is installed. New installs are forbidden; the required JIT proof must come from GitHub CI. **This is not a demonstrated resolution of the CI timeout.**

`test/several-feed-speed.integration.spec.ts` creates three live places for one fictional account: exactly 300 people per family, five generations with verified parents, spouses from outside the descendant line, children, 100 public events and 100 published posts by a different fictional account. Autovacuum is disabled before loading. Separate databases cover fresh tables without column statistics, tables analyzed while empty, and populated/analyzed tables. Endpoint statements run on one session with `statement_timeout=5s`, `jit=on`, and `jit_above_cost=0`; every database query, including authentication, must finish under one second. The handler must make exactly four sequential Home statements and two Events statements, return all three families and nonempty feeds, with no unavailable sections.

The test refuses to pass without real JIT. `SEVERAL_SPEED_NO_JIT=1` is explicitly a diagnostic override, not JIT acceptance evidence. `SEVERAL_SPEED_VARIANTS=1` additionally exercises disabled hash joins, disabled nested loops, and named statements with forced generic plans. `SEVERAL_SPEED_EXPLAIN_DIR` optionally writes bounded `EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)` plans; diagnostic EXPLAIN time is excluded from endpoint timings. A separate policy-equivalence check compares canonical and batched hidden-person sets for two readers of a private branch, with and without a block.

SQL changes materialize and deduplicate the aggregate circle inputs (the recursive walks already use `UNION` visited states), bound permitted posts before name projection with the continuation filter applied before the local limit, and share one materialized branch-policy set per family across requests and unread. The branch-wall builder has an opt-in batched block check: it materializes the same claimed-account/active-membership union for near people before joining blocks in both directions. Its default output and all legacy callers remain unchanged. This also touches the shared `src/database/repositories/branch-wall.ts`; no migration, dependency, switch activation or deployment is involved. `community-feed-sql.ts` keeps its existing released visibility predicate.

Fresh-table EXPLAIN estimates on the same fixture: old/new places 4,002/334; dates 596,791/2,323; news 596,527/2,175; requests/unread 7,156,665/4,698. These are planner costs, not elapsed milliseconds. Without JIT, old directory statements took 112–126 ms and requests 638–998 ms; revised default statements took about 22–194 ms. The old SQL **also passes the one-second test without JIT**, so those diagnostic timings do not supply the required old-fails/new-passes proof. Do not enable or declare the CI issue fixed until that proof runs with `pg_jit_available()=true`.

Final local verification of these changes: 22 focused files / 306 tests passed (several-feed unit/integration/privacy, circles unit/integration, privacy reads 00–09 and every architecture file), plus the normal API typecheck. Each file ran separately through `~/.cache/kft-heavy.sh`, database files through the requested `dbtest.sh`, with `NODE_OPTIONS=--max-old-space-size=1400`. The speed fixture's explicit no-JIT diagnostic matrix passed 15/15 (three statistics states, four planner modes and three policy-equivalence checks); final data statements ranged from 21.6 to 193.1 ms. Its default acceptance run failed all three speed cases at the JIT-availability prerequisite, as intended on this binary. The old `3ce894b2` SQL was restored temporarily for measurement inside a `try/finally`; current edits were restored and the full focused verification rerun afterward. No old-fails/new-passes JIT proof is claimed.

Hand-off: story R13-SPEED, branch `agent/SEVERAL`, no commit SHA (commits forbidden for this task). Changed files are the several-feed service, family-circles service, shared branch-wall repository, new speed integration spec, and this document. Existing uncommitted names fixtures/parity test and the existing untracked directory were retained. No migration, package, app module, lockfile or CI file changed. Remaining work is the JIT-capable old/new proof in GitHub CI and any resulting SQL correction. No local installation is authorized.

An executable names parity comparison against the pre-R13 implementation at 868ba6ed was added, comparing returned projections and complete SQL argument lists. The reference source is checked into a test fixture so the test does not spawn git or depend on available repository history.

## R13 follow-up: shared switch-off parity (29 December 2026)

Historical record of the earlier partial delivery on `agent/SEVERAL`: that session left the Home addition source and its regression outstanding. The current implementation and verification above supersede that source-gap status. The earlier session itself changed no production policy or feed SQL.

`test/several-shared-off-parity.spec.ts` adds executable comparisons against frozen production sources from `868ba6ed`. Circles cover verified/unverified readers and forward/reverse walks with and without the family line. Link lists cover incoming/outgoing populated projections and both relation options. Inbox lists cover populated responses, unread counts and a continuation cursor. Notice eligibility covers LINE/ALERT SQL, relative eligibility and the moderation predicate. Branch-wall coverage compares all public SQL builders' default output and private/no-private hidden-set reads. Every exercised database call compares complete SQL text and argument lists. The existing names parity file remains the names comparison. No differences were found in these exercised switch-off paths; this is bounded test coverage, not a claim that every possible service input was enumerated.

Five `test/fixtures/r13-before-*.txt` files preserve the reference implementation. The two large services keep verbatim imports, helpers and tested methods in a class shell; the other three preserve the full source. Tests do not invoke git or require historical commits at runtime. A deliberate mutation replacing the link participant's claimed-account predicate with NULL made both new link comparisons fail on the SQL equality assertion; restoration ran in `finally`. This is a parity-test sensitivity check, not an old-fails/new-passes Home regression proof. Parity tests appropriately pass against the reference behavior.

Final verification: 12 individual files / 64 tests passed: shared parity 14, existing names parity 1, feed unit 8, feed integration 13, feed privacy integration 3, and seven architecture files totaling 25. Every file ran separately through `~/.cache/kft-heavy.sh` with `NODE_OPTIONS=--max-old-space-size=1400`; database files used `API_DIR` pointing to this folder and the prescribed `dbtest.sh`. The first database attempt was blocked by the sandbox; rerunning with local-service access passed. Normal and strict API typechecks passed through the heavy wrapper. `git diff --check` passed. The final shared parity run passed after fixture reduction and after restoring the deliberate mutation. The JIT requirement remains GitHub-only; no local installation or JIT acceptance proof was attempted.

Hand-off: R13 follow-up, branch `agent/SEVERAL`, no commit SHA (commits forbidden). Changed files: this document, `test/several-shared-off-parity.spec.ts`, and five `test/fixtures/r13-before-*.txt` references. No shared production file, migration, dependency, lockfile, feature switch, deployment or other checkout changed. The pre-existing untracked directory was left alone. That earlier hand-off left requested part 1 outstanding; the current delivery below supersedes that statement.


## Current hand-off: R13 confirmation source and route boundaries

Story R13, branch `agent/SEVERAL`; commit SHA: none (commits forbidden). The implementation is present and the functional regression files pass. Full speed acceptance remains blocked on a JIT-capable PostgreSQL runtime; no local installation or switch activation is authorized or claimed.

Files changed in this delivery:

- `packages/contracts/src/several-feed.ts`: addition item kind.
- `services/api/src/modules/change-requests/family-add.service.ts` and `index.ts`: shared candidate builders and public feed-policy export.
- `services/api/src/modules/change-requests/confirmation-sql.ts`, `confirmation-feed-sql.ts`, `confirmation-birth-sql.ts`, `confirmation-name-sql.ts`, `confirmation-older-sql.ts`: extracted released queries and bounded SQL eligibility projections.
- `services/api/src/modules/several-feed/several-feed.service.ts` and `several-feed.controller.ts`: materialized per-family additions in the fourth statement, cursor support and exact switch-off response.
- `services/api/test/several-feed.integration.spec.ts` and `several-feed.spec.ts`: regression, parity and query-budget coverage.
- `services/api/test/fixtures/r13-confirmation-candidates-before.txt` and `r13-confirmation-branch-before.txt`: verbatim previous candidate SQL.
- This document, corrected last.

`app.module.ts`, `package.json`, the lockfile, `.github/` and migrations were not changed. The pre-existing untracked directory was left untouched. The older planner costs and timings above are historical measurements of the earlier SQL, not measurements of this added confirmation policy.

## Current database settings (migration 172)
Migration 172 uses ALTER DATABASE current_database() SET jit=off, catches insufficient_privilege with NOTICE, and its down migration RESETs jit; the database owner must apply it if permission is denied.
Database defaults apply to new PostgreSQL connections: recycle existing API pools and Supabase/Supavisor server connections after migration; [Supavisor transaction pooling](https://supabase.com/docs/guides/integrations/build-a-supabase-oauth-integration/database-token-access-for-trusted-partners) reuses server sessions, so restarting only API clients may be insufficient (no startup jit option is used).
Disposable clones reapply the same migration in their shared creation helper before opening test connections; startup checks SHOW jit once and warns if on, and R13-SPEED asserts off with the unchanged one-second budget and printed plan times.
