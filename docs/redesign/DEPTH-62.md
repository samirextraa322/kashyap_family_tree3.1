# DEPTH-62: physical trips and remaining request depth

Status: **calendar bulk implementation complete; manager database/HTTP verification pending. Notifications remain partial.**
Branch `agent/SAFE-61`, base `200859c3`, changes uncommitted as requested. Work stayed in this folder; production changes are in `services/api`.

## Calendar follow-up (SAFE-61, 1 January 2027)

The calendar list, browse and period paths now pass one bounded event-ID array to `calendar-page.ts`. Its single statement composes the canonical event-page SQL for invitations, management grants, selections, invited accounts, RSVP counts/proxies, proxy candidates, inviter identities and names. The existing `detail()` renderer accepts these request-local inputs; event-page readers keep their scalar functions. No event/page loop issues SQL. Photos, groups, revision changes and cancellation-notice totals belong to the separate event-page/roster paths; list rendering does not call them.

The circle projection reuses `viewerLinksSql`, the subject/minor SQL and the native classifier/projection. It retains the distinct viewer rules: invitation/name audiences use their original verified viewer, while proxy targets use the reader's actual verified membership and scoped assignments. Selected-place Person overrides, including a null Person, are preserved. The branch-wall projection uses the same hidden-person, account-identity and connected-household SQL as `branchHidden`; connection consent, blocks and minor exclusions remain in their canonical builders. No cross-request authority cache was added.

Both reminder catch-up inserts now have an opt-in transport combination for page reads: the exact existing day insert is a data-modifying CTE before the exact existing offset insert. Scalar callers still send the original two statements. Inbox catch-up stays unchanged. Page selection, catch-ups and the validated reach-setting read start together; after they settle, one projection is read and rendering needs no more SQL. Browse sequence/cursor handling and period/day counts retain their original queries and ordering.

| Measurement | Before | After |
| --- | --- | --- |
| Manager's ordinary HTTP trip-probe observation | 51 statements | HTTP assertion ≤8; manager run pending |
| Manager's admin HTTP trip-probe observation | 115–121 statements | HTTP assertion ≤8; manager run pending |
| Local unit fixture, 5 events | 16 statements on HEAD's service (regression fails) | 5 statements |
| Local unit fixture, 40 events | Per-event growth in old path | 5 statements |
| Service scheduling, two connections, injected 60 ms/trip | Old per-event scheduling | 3 waves / 180 ms, both page sizes |
| Same simulation with one preceding authentication read | — | 4 waves / 240 ms, both page sizes |
| Database `countQueries`, 5 versus 40 events, five audiences × family switch off/on | Old path grows with events | Assertion: exactly 5 in both; manager run pending |

The five service statements are inbox catch-up, combined reminder catch-up, reach settings, page selection and bulk projection. Period pages add their existing day-count statement. These source/unit numbers exclude real authentication/wall middleware, connection-mode SETs and the asynchronous usage write; the HTTP probe assertion covers actual warm endpoint trips, so it must be run before treating the full endpoint limit as verified. No new live or PostgreSQL measurements are claimed.

`calendar-page.spec.ts` checks page-size independence, the two-connection schedule, native JSON property order and nameless-proxy fallback, unchanged reminder SQL/parameters, native/bulk circle classification, parameter substitution and error propagation. Swapping only the service back to HEAD makes the count regression fail at 16 statements for 5 events; the edited source was restored in `finally`. Database additions compare serialized bytes against scalar event readers for ordinary/admin/half-approved/blocked/minor/organizer/cancelled cases with the family switch off/on; they also check 55-row browse/period paging, dots and cursors. Existing connected-family guest and annual-occurrence fixtures now compare native versus bulk rendering too.

Current verification: 27 targeted unit/architecture suites, 240 tests passed through `~/.cache/kft-heavy.sh`; standard and strict typechecks passed. Final standard typecheck includes the new database test sources; database execution remains manager-only. No database test was attempted, no refused tool was retried, and no commit/push/merge was made. Existing unrelated untracked store/cache directories remain untouched. No migration, package, lockfile, app-module or CI change.

Manager database suites with new assertions:

- `test/slow-sql-61.integration.spec.ts` — countQueries 5/40, scalar JSON/order parity, browse/period paging/counts/cursors, warm HTTP ≤8.
- `test/calendar-event-view.integration.spec.ts` — dual names, audience snapshots, changes/cancellations and device time.
- `test/calendar-recurrence.integration.spec.ts` — private approved annual occurrences, family switch off.
- `test/several-family-jobs-chat.integration.spec.ts` — connected-family guests and selected-family annual occurrences.

Also run scalar-reader/shared-rule neighbours: `test/calendar-late-claimer.integration.spec.ts`, `test/calendar-delivery.integration.spec.ts`, `test/calendar-rsvp-proxy.integration.spec.ts`, `test/calendar-roster.integration.spec.ts`, `test/calendar-roster-names.integration.spec.ts`, `test/calendar-audience.integration.spec.ts`, `test/calendar-query-count.integration.spec.ts`, `test/family-circles.integration.spec.ts`, `test/family-branches-wall.integration.spec.ts`, `test/family-branches.integration.spec.ts`, `test/several-family-content.integration.spec.ts`, `test/several-family-reads.integration.spec.ts`, `test/notification-inbox.integration.spec.ts` and `test/calendar-visibility-plan.integration.spec.ts`.

Files: calendar service, new `calendar-page.ts`/`calendar-detail-sql.ts`, shared calendar audience/proxy/name/late-claimer helpers; branch-wall identity SQL helpers; genealogy circle SQL/projection exports; the four database suites above, new unit suite and parity helper; this document. Common builders were extracted without changing their scalar callers' rules or query results. Their unit neighbours and architecture ratchets pass; database callers remain for the manager.

## Earlier DEPTH-62 work (historical)

The following sections describe the earlier inbox/probe work and its then-open calendar path; the calendar follow-up above supersedes those calendar limitations.

## Steps before / after

These are source-level component counts, not live latency measurements or full endpoint depth claims. A "step" below means a dependency barrier; physical queries competing for two connections can require additional waves.

| Component | Steps before | Steps after | Physical statements before / after |
| --- | --- | --- | --- |
| Inbox event actor/chat sender names + event revision details, when both needed | Two independent reads occupying two detail lanes | One combined read occupying one lane | 2 / 1 |
| Inbox detail task scheduler | Five tasks through two lanes | Four tasks through two lanes | Depends on nested helpers |
| Remembrance: own person → circles → branch wall → names | 4 component barriers; circles has internal reads | 3 component barriers: own person → circles and wall together → names | Unchanged |
| Calendar inviter: hosts → reader → visibility → names | 4 component barriers; visibility has internal reads | 3: hosts and reader in one query → visibility → names | Identity queries 2 / 1 |
| Warm ordinary statement, physical connection already in request deadline mode | 1 query | 1 query | 1 / 1 |
| First bounded statement on a connection in default deadline mode | SET, then statement | SET, then statement | 2 / 2 |
| Full notifications after list; full calendar after sign-in | Nested request, circle, proxy and per-event work | Still nested; two-step target remains open | Manager measurement pending |

## Physical-trip probe and the live two-trip observation

`test/support/trip-probe.ts` installs on an idle physical pool's acquire/release events. Each physical `client.query`, including SET and transaction control, incurs a configurable delay (20 ms by default). It records statement count, current/peak acquired connections and elapsed time, retaining no SQL, values, results or connection configuration. Stop requires all checkouts to have returned. It restores the physical query method on release and captures that method before wrapping, avoiding the earlier checkout-proxy recursion problem.

`test/depth-62.spec.ts` uses fake time to demonstrate that four serial trips cost 80 ms while four independent trips under the two-connection cap cost 40 ms. It also checks rejection/release restoration and BEGIN/SELECT/COMMIT counting. Two new physical connections cost four client.query calls for two cold statements; the same warm connections cost exactly two calls for two statements.

Source inspection of `DatabaseService.query/getClient` and `request-query-budget.ts` finds no ordinary-read BEGIN/COMMIT, health check, type lookup or checkout query. The checkout adds SET only when its remembered deadline mode differs, including after explicit deadline changes. The proxy forwards each caller query exactly once. The installed pg driver's extended-query path sends Parse, Bind, Describe and Execute without awaiting a separate parse response.

The slow-query duration begins **before** connection admission and checkout. It includes waiting behind another query under the two-connection cap, pool waiting and any deadline SET, as well as the statement itself. Consequently 125–145 ms does not establish two wire trips for an ordinary warm statement. Cold deadline setup is a confirmed two-query path; repeated warm extra trips, pool wait versus proxy latency, and the live cause remain **unresolved**. There was no live-server access and no speculative deadline removal.

## Changes and answer preservation

`inbox-event-details.ts` combines the canonical `memberNameRowsSql` and event-revision projection in a single parameterised SELECT with two JSON arrays. The calendar module exports its projection and existing renderer through `index.ts`; the standalone `eventNoticeDetails` still uses those same functions. Name filtering, earlier-invitation checks, revision ordering and wording are unchanged. Only already-JSON person/revision values and primitive string/number fields cross the aggregate boundary; no native Date or bigint projection is replaced with JSON decoding. Empty/single-projection cases retain their original helpers.

Calendar's inviter identity SELECT includes the reader's Person as a scalar subquery, using the same selected-family `accountPersonSql` helper. `namesShownTo` still runs before fetching authorized names. Empty host results yield no names, as before. Remembrance loads fresh circles and the fresh branch wall together, then intersects their results before fetching names. No new authority cache or feature switch is introduced.

The unit regressions cover a 30-row event/chat page, exact calendar rendering for visible/hidden organizers, and remembrance exclusion of a hidden Person while both privacy reads run. Against HEAD's original inbox and calendar service files, all **three** new production-change regressions failed: 3 queries instead of 2 for the inbox fixture, 3 instead of 2 for calendar inviter rendering, and the branch wall had not started while circles were pending. The original files were restored to the edited versions in a `finally` block after each experiment. Probe tests passed on the old production code, as expected for measurement infrastructure.

`slow-sql-61.integration.spec.ts` adds native-versus-combined projection JSON parity checks to its existing ordinary/admin/half-approved/blocked/minor fixture with several families off/on. An additional HTTP case warms each endpoint, then compares exact response text under the physical 20 ms trip delay and asserts at most two acquired connections. The ordinary inbox must return 30 rows. It reports only role labels, switch, path, count, duration and peak connections. This case reports latency and limits connections; **it does not enforce the requested two-step endpoint depth**. These database/HTTP additions have not been run by this builder.

## Verification and manager runs

All heavy checks used `~/.cache/kft-heavy.sh`, one command at a time. Final verification: **25 targeted unit/architecture suites, 175 tests passed**. These cover DEPTH-62, SPEED-59/60, NIGHT-61, database deadline/JIT/logging, notification family/text targets, shared/name off-parity, analytics, related features, calendar delivery/roster/idempotency/time, BS gates, and all seven architecture suites. Standard `tsc --noEmit -p tsconfig.json` and strict `tsc --noEmit -p tsconfig.strict.json` both passed. `git diff --check` passed. No whole suite was run and no architecture baseline was rewritten.

Callers inspected: `eventNoticeDetails` is used by inbox rendering and the SPEED-60/calendar-event-view tests; the inbox now delegates through `inboxEventDetails`. `withInviters` serves `listEvents` and `getEventById`; their unit neighbours passed and their database caller suites are listed below. `remembranceNames` serves the inbox request-name callback and final remembrance/subject rendering. Its changed scheduling has its own old-code failure test.

Manager database suites:

- `test/slow-sql-61.integration.spec.ts` (new aggregate parity and delayed HTTP cases)
- `test/calendar-event-view.integration.spec.ts`
- `test/notification-inbox.integration.spec.ts`
- `test/speed-59.integration.spec.ts`
- `test/calendar-late-claimer.integration.spec.ts`
- `test/calendar-delivery.integration.spec.ts`
- `test/calendar-visibility-plan.integration.spec.ts`
- `test/several-family-notices-export.integration.spec.ts`
- `test/several-privacy-controls.integration.spec.ts`
- `test/several-privacy-neighbours.integration.spec.ts`
- `test/several-privacy-released-apps.integration.spec.ts`
- `test/several-privacy-receipt-regression.integration.spec.ts`

No database test was attempted, per the manager-run instruction. No refused tool calls occurred.

## Remaining work

Notifications still have nested request-notice/name reads, relative-joined circles, family-add asking/admin transactions, remembrance context rereads, post-answer and photo-related paths. Calendar still performs proxy-context work, per-event detail reads and inviter visibility/name reads after sign-in. These require further explicit batch projections using the existing authorization predicates. Neither endpoint has a verified two-step depth ceiling. Full serialized HTTP parity across the requested audiences and switch states awaits the manager's database runs; source review and unit examples are not proof of that contract.

Files changed: calendar `calendar-event-view.ts`, `calendar.service.ts`, public `index.ts`; notifications `inbox-event-details.ts` (new), `notification-inbox.service.ts`; tests `depth-62.spec.ts` (new), `support/trip-probe.ts` (new), `night-review-61.spec.ts`, `slow-sql-61.integration.spec.ts`; this document. No app module, package, lockfile, CI, migration or architecture baseline changes. Existing untracked package-store and Python-cache directories were left untouched. No commit, push or merge; no new commit SHA.
