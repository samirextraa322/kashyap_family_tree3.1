# R13 server Home and Events contract

Working implementation on `agent/SEVERAL`, dormant. No rollout, mobile changes, migration, commit or deployment.

## Requests

Both routes require the existing `Authorization: Bearer …` account session. They are account reads: without a selector they enumerate only the caller's live, claimed, unarchived places in active families. Waiting joins, ended places and unavailable accounts grant no access. Family directory data is private to this caller.

`FAMILY_SEVERAL_ENABLED=true` is required. Off or missing returns the same 404 envelope/message as an unknown route, before authentication. No capability or other switch is enabled by this work. Existing routes retain their contracts.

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
| `kind` | `EVENT`, `BIRTHDAY`, `REMEMBRANCE`, `POST`, `LINK_REQUEST`, `RELATIVE_INVITATION` |
| `date` | Event/request/post UTC instant; birthday/remembrance civil AD `YYYY-MM-DD`; nullable |
| `title` | Stored event/post title or permitted birthday/remembrance Person name; null for request summaries |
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

Calendar visibility, recurrence, private-branch membership, circle classification and subject consent, birthday policy, community list policy, member names, reply notice eligibility and inbox eligibility use their existing implementations/public policy builders. No cross-family context is synthesized, and every content statement rechecks live source membership before sorting/counting/limiting. Existing indexes from 149/169 cover family feed access; no migration 172 is added.

## Known remaining scope

The request summary currently includes participant link requests and the caller's waiting relative invitations. It does **not** yet include the existing `/change-requests/to-confirm` family-addition confirmation list. That list's live independence, duplicate and private-branch review rules require a shared batch-policy refactor before it can fit this statement budget. Do not treat this document as completed R13 acceptance or enable the feature with that source missing. Legacy family-addition reads retain their existing rules and contracts.

No real 50-family latency/EXPLAIN benchmark or mobile rendering validation is claimed. Full launch benchmarking and P4/P7 display decisions remain rollout work.

## Verification record

- Affected integration batch before the memory interruption: 16 files, 202 tests passed, one worker.
- Final R13 file after all feed changes: 13/13 passed under `NODE_OPTIONS=--max-old-space-size=1400`.
- Final focused privacy file: 3/3 passed; runtime inventory 566 routes, no unregistered entries.
- Unit/architecture verification: 17 files, 153 tests passed. Normal and strict API typechecks passed; contracts rebuilt with the installed TypeScript compiler (pnpm build was unavailable locally).
- Prior `app.module.ts` registration restored temporarily for regression proof: R13-T01 failed with expected HTTP 404; current registration restored in `finally` and final R13 tests passed.
- No commits, pushes, deployments, activation, mobile edits or migration edits. The family-addition source gap and authentication exclusion from the four-data-query budget remain as described above.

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

Partial delivery on `agent/SEVERAL`; **the Home family-addition confirmation source is still not implemented**. Its required two-family/eligibility/private-branch/already-answered/paging regression is also outstanding. The existing source-gap warning above continues to apply. No production policy or feed SQL was changed in this follow-up.

`test/several-shared-off-parity.spec.ts` adds executable comparisons against frozen production sources from `868ba6ed`. Circles cover verified/unverified readers and forward/reverse walks with and without the family line. Link lists cover incoming/outgoing populated projections and both relation options. Inbox lists cover populated responses, unread counts and a continuation cursor. Notice eligibility covers LINE/ALERT SQL, relative eligibility and the moderation predicate. Branch-wall coverage compares all public SQL builders' default output and private/no-private hidden-set reads. Every exercised database call compares complete SQL text and argument lists. The existing names parity file remains the names comparison. No differences were found in these exercised switch-off paths; this is bounded test coverage, not a claim that every possible service input was enumerated.

Five `test/fixtures/r13-before-*.txt` files preserve the reference implementation. The two large services keep verbatim imports, helpers and tested methods in a class shell; the other three preserve the full source. Tests do not invoke git or require historical commits at runtime. A deliberate mutation replacing the link participant's claimed-account predicate with NULL made both new link comparisons fail on the SQL equality assertion; restoration ran in `finally`. This is a parity-test sensitivity check, not an old-fails/new-passes Home regression proof. Parity tests appropriately pass against the reference behavior.

Final verification: 12 individual files / 64 tests passed: shared parity 14, existing names parity 1, feed unit 8, feed integration 13, feed privacy integration 3, and seven architecture files totaling 25. Every file ran separately through `~/.cache/kft-heavy.sh` with `NODE_OPTIONS=--max-old-space-size=1400`; database files used `API_DIR` pointing to this folder and the prescribed `dbtest.sh`. The first database attempt was blocked by the sandbox; rerunning with local-service access passed. Normal and strict API typechecks passed through the heavy wrapper. `git diff --check` passed. The final shared parity run passed after fixture reduction and after restoring the deliberate mutation. The JIT requirement remains GitHub-only; no local installation or JIT acceptance proof was attempted.

Hand-off: R13 follow-up, branch `agent/SEVERAL`, no commit SHA (commits forbidden). Changed files: this document, `test/several-shared-off-parity.spec.ts`, and five `test/fixtures/r13-before-*.txt` references. No shared production file, migration, dependency, lockfile, feature switch, deployment or other checkout changed. The pre-existing untracked directory was left alone. Outstanding: all of requested part 1, including its regression and bounded shared confirmation policy; no completion of that part is claimed.
