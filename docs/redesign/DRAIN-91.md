# DRAIN-91 — bounded shutdown, readiness and push lanes

Work stays in this checkout on `agent/DRAIN-91`. No commit, push, deployment, installation, migration, feature enablement or user-limit change. Only API source/tests and this report change. No Flutter, database server, browser, internet or real provider is used.

## Deploy timeline

Times below are application deadlines from the first SIGTERM/SIGINT, not measured Render behavior. They assume the Node event loop can run; a blocked event loop needs the host's independent termination deadline.

- **0 seconds:** mark draining synchronously. New readiness calls return 503 without probing dependencies. Stop tracked interval admissions and reject further background-role admission. Call Node HTTP `close()` to stop accepting connections and `closeIdleConnections()` for idle keep-alive connections. Remove chat upgrade admission and send existing chat sockets code **1012**, `Service restart`.
- **0–1 seconds:** phones can acknowledge the WebSocket close; remaining sockets are terminated after one second. A close frame is a reconnect hint, not proof a phone has reconnected.
- **0–20 seconds:** active HTTP requests can finish using the existing database, Redis and media clients. Closing the listener does not cancel a running mutation. Finished requests release their connections. A second signal joins the same stop and cannot start Nest destruction early.
- **By 20 seconds:** destroy remaining HTTP connections. A hung request cannot delay the job drain further. Interrupted responses retain their existing idempotency requirements; do not blindly replay writes.
- **Next, at most 2 seconds:** await the actual passes of calendar delivery, recurrence, birthday, shraddha, calendar audience repair, newcomers, family-add, family-code join reminders and opened connections. Stop/await the existing notification, audit, image, orphan, legacy-media and backfill workers before asking Nest to close dependencies. These waits are bounded; they cannot promise a hung SQL transaction completed.
- **Normally before 25 seconds:** `app.close()` performs the existing destruction of Redis, media and database resources. Redis QUIT gets one second, then disconnects. Successful shutdown exits 0.
- **At 25 seconds:** an independent application watchdog exits 1 if anything remains hung, including a destroy hook. The host must allow at least 30 seconds before SIGKILL. Hard exit is bounded termination, not guaranteed completion of in-flight work.

The installed `@nestjs/core/nest-application-context.js` calls `callDestroyHook()`, then `callBeforeShutdownHook()`, then `dispose()`, then `callShutdownHook()`. A test executes this installed lifecycle and records that order. Therefore neither `beforeApplicationShutdown` nor ordinary Nest signal hooks can establish HTTP-first draining. Both entrypoints now own their signals and call Nest close only after draining. Startup-wide deadlines, including worker initialization before its signal registration, are outside this change.

## Readiness and its consumers

**Manager's change after review (2 January 2027).** Redis is reported (`redis: down`, `status: degraded`) but does not turn the answer into 503: Render watches this address and restarts a server whose probe fails, which would take the working parts away from everybody while Redis is out. The lazy health connection gets 2.5 seconds to open (server in Singapore, database in Mumbai), its queries one second. A lane takes 200 devices while several families is off (no per-device permission checks: 107 seconds at most) and 25 once it is on; with 25 always, the 10,000-reminder database test became far too slow. Where the text below says otherwise, this paragraph wins.

**Checked by the manager with a real process, PostgreSQL 16 and Redis 7 on the laptop:** the started server was sent SIGTERM twice while a request's body was still arriving. That request got its answer, a new connection was refused, and the process ended with code 0 after 3.1 seconds. The same run showed `redis: down` with Redis up: the PING reply is a Buffer unless asked for as text. Repaired; the unit test now answers with raw bytes. Not checked: Render itself, and a phone's chat reconnecting.

`/health` keeps its existing liveness body and behavior. The phone wake ping uses it. Checked-in `render.yaml` actually selects `/health/ready`; no claim is made about the live dashboard.

Consumers found before editing:

- `.github/workflows/ci.yml`: Android job startup checks.
- `infra/docker/api.Dockerfile`, `infra/staging/compose.yml`: five-second enclosing probes; `infra/staging/deploy.sh`: post-deploy check.
- `scripts/verify-runtime-containers.sh`, `connect-usb-test.ps1`, `real-journey.sh`, `build_internal_preview.py` and its test.
- `infra/staging/README.md`, `infra/render/README.md`: operator checks.
- API open-route architecture tests, settings HTTP/database tests, and revert-cascade/family-walls/family-code-join integration tests.

Readiness preserves the existing field names and shapes and adds `redis` and `draining`. While draining, no dependency check runs and `dbLatencyMs` is zero rather than reporting a fictitious four-second query. It probes SQL, storage and Redis concurrently. Redis requires an actually ready connection and a PONG with an ioredis command deadline of one second. Storage waiting is capped at three seconds, and the whole response at four seconds. PostgreSQL uses one lazy health connection with one-second driver acquisition, statement and query deadlines; a failing query destroys its checked-out client. Concurrent probes share the SQL check. Ordinary request/pool/user limits remain unchanged.

The calendar staleness aggregate runs on a tracked 60-second interval, outside the request path. Readiness serves its last successful value, keeping that value on refresh failure; before any successful sample the optional field is absent, as it previously was when unavailable. It is a cached observation, not a fresh aggregate or worker-progress guarantee. Health probes do not send email/push, scan files or establish backup/privacy/provider acceptance.

## Push lease and durable state

The existing provider has 25 concurrent HTTP sends, an eight-second OAuth deadline and an eight-second HTTP deadline per device. Background permission SQL had no finite request deadline, so a batch-size cap alone could not prove safety. The two permission queries now each have a 20-second acquisition/query budget: a timed-out checked-out connection is destroyed and a late acquisition is released without running SQL. Batch authorization also has a 40-second waiting bound; expiration returns a definite unsent TRANSIENT outcome and a late authorization result cannot initiate a send.

`20 + 8 + ceil(N / 25) × (2 × 20 + 8) + 15 < 120`: claim acquisition/query gets 20 seconds, OAuth eight, each device two 20-second permission queries and eight-second HTTP, and the entire outcome journal 15 seconds. **25 devices take at most 91 seconds; 26 require a second wave and can take 139 seconds.** The runtime therefore caps each claimed lane at **25 devices** even with `PUSH_BATCH_SIZE=500`; configuration defaults and validation remain unchanged. With multiple configured lanes, each gets its own bounded batch. The pass selects at most that many devices per lane; the remainder stay PLANNED and dispatch finalization keeps them PENDING for the next pass. A fake-timer provider test separately verifies that the 50-device sending stage alone takes 104 seconds, leaving insufficient room for those claim/journal deadlines.

The outcome-journal transaction, including acquisition and COMMIT, also has an absolute cutoff 119 seconds from before claim acquisition, destroying its connection on expiration. This keeps both sending and journaling inside the attempt lease; dispatch finalization happens afterward without sending.

Monotonic elapsed time prevents wall-clock corrections extending these bounds. An absolute send cutoff is derived conservatively from the time before the attempt-claim query, with a ten-second margin inside the lease. Each device must have a full eight-second send window after authorization. If claim acquisition/return or preparation consumed the window, the provider does not initiate the send. Existing claim IDs, unique attempt rows, durable provider observations, terminal outcomes and expired-SENDING-to-UNKNOWN recovery are preserved. ACCEPTED and uncertain outcomes are never blindly resent. SQL persistence can still fail or reach its deadline: this is not an exactly-once phone-delivery promise. Uncertain attempts remain visible for reconciliation; they are not silently deleted or turned into fresh sends.

## Host settings and operational acceptance

Keep a direct Node process (the checked-in image uses Node 20) receiving SIGTERM/SIGINT, with **at least 30 seconds termination grace** and an independent hard kill. Avoid a shell that swallows signals. Keep the enclosing readiness timeout **at least 5 seconds**. Do not change the phone liveness route. Use an always-on host for reminders; sleeping cannot deliver on schedule.

Keep `DB_POOL_MAX=4` and `PUSH_MAX_PARALLEL_BATCHES=1` for the reviewed single-process deployment. The additional lazy health connection changes the maximum session budget from six to **seven per process** (four main, two journal, one health), **fourteen during a two-process roll**, plus operator/migration clients. Verify provider capacity before rollout. No deployment/settings files were edited here.

Real Render signal forwarding, traffic removal timing, termination grace, overlapping instances, live connection/session limits, actual cold wake, phone reconnects and provider delivery were not exercised. Verify those with fictional data on an authorized host before treating this as operational acceptance. No real database/Redis/provider interoperability or database integration tests are claimed.

## Validation and hand-off

- **Story / branch / base:** DRAIN-91 / `agent/DRAIN-91` / `49f7a834`. No commit SHA created, no push or merge. The unrelated untracked Windows-style pnpm cache directory is left alone.
- **Regression proof:** temporarily restored the tracked production files from HEAD, ran the three new suites against those old implementations, and restored every edit in `finally`. **26 failed, 8 passed, 34 total** (`/tmp/drain91-before.log`). The actual old HTTP entrypoint destroys the fake dependency while the request is still running; the assertion fails on that observed hook call. Other failures cover Redis/probe/cache behavior, the nine timer waits, startup backfill tracking, socket closure, the 500-device cap and bounded SQL/journal behavior. The eight passing controls include the installed Nest order and standalone coordinator/provider tests; they are not mislabeled as old-code failures. Old-version execution disables ts-jest diagnostics because the new APIs do not exist there; runtime assertions still execute. All deadlines in new tests use fake timers, not seconds of real sleeping.
- **Final normal typecheck:** passed, `tsc --noEmit -p tsconfig.json` (`/tmp/drain91-tsc-final.log`).
- **Final strict typecheck:** passed, `tsc --noEmit -p tsconfig.strict.json` (`/tmp/drain91-strict-final.log`).
- **Final requested units / architecture:** **71 suites, 552 tests passed**, including all seven architecture suites; no baselines refreshed (`/tmp/drain91-final-units.log`). The exact 71-path manifest is `/tmp/drain91-final-files.txt`. It contains all plain health/drain, notification/push, calendar/birthday, chat, Redis-related and database specs plus the directly changed workers' available unit neighbors; integration files are excluded.
- **Last focused check:** after setting the skipped drain probe's latency to zero, all **three new suites / 34 tests passed** again (`/tmp/drain91-last-focused.log`). This final adjustment changes only that numeric fallback; normal and strict typechecks above and the complete requested/caller suites passed before it. No other source edits followed.
- **Earlier checks corrected before the final run:** a direct notification worker hook was initially bounded and failed its existing wait-for-cycle test; the final code preserves that direct behavior and bounds only the signal-owned, idempotent stop. An entrypoint test initially lacked a Swagger mock and aborted its harness; the final harness disables docs explicitly and passes. An early old-code-only permission test timed out under Jest; its final version asserts fake-time completion before awaiting and now fails the old code immediately. These failed attempts are not counted as passing checks.
- **Additional shared-callers check:** **11 suites, 156 tests passed** (`/tmp/drain91-callers.log`): analytics, account deletion, profile onboarding/privacy/analytics wiring, retention, community reels, link sample review, link requests/commit and media storage. The previously documented community-reel baseline failure did not reproduce in this run. Together with the requested run: **82 suites / 708 tests passed**.
- **Static scope:** `git diff --check` passes. No app module, package/lockfile, workflow, deployment file, migration, mobile/admin file or architecture baseline changed.
- **Not run:** full API suite, integration tests, real database/Redis/provider, HTTP listener or WebSocket network interoperability, Render deploy/wake/drain, Flutter, browser, internet. HTTP servers, sockets and exits in the new tests are fakes; the Nest hook ordering itself uses the installed runtime. No live host or secret settings were read.

Heavy commands run sequentially through the builder lock, from `services/api`:

```sh
~/.cache/kft-heavy.sh ./node_modules/.bin/tsc --noEmit -p tsconfig.json
~/.cache/kft-heavy.sh ./node_modules/.bin/tsc --noEmit -p tsconfig.strict.json
# Exact paths are retained in /tmp/drain91-final-files.txt; output in /tmp/drain91-final-units.log.
~/.cache/kft-heavy.sh ./node_modules/.bin/jest --maxWorkers=1 --runTestsByPath $(cat /tmp/drain91-final-files.txt)
~/.cache/kft-heavy.sh ./node_modules/.bin/jest --maxWorkers=1 test/analytics.spec.ts test/account-deletion.spec.ts test/profile-onboarding.spec.ts test/profile-privacy-omission.spec.ts test/retention.spec.ts test/community-reel.spec.ts test/profile-analytics-wiring.spec.ts test/link-sample-review.spec.ts test/link-requests.spec.ts test/link-commit.spec.ts test/media-storage.spec.ts
# Old implementations only, with edits automatically restored afterward:
~/.cache/kft-heavy.sh ./node_modules/.bin/jest --maxWorkers=1 test/drain-91.spec.ts test/drain-91-database.spec.ts test/drain-91-entrypoint.spec.ts --globals '{"ts-jest":{"diagnostics":false}}'
```

`DatabaseService.checkHealth()` is called by readiness and the existing database health/recovery tests. New `pushLeaseQuery()` is used only for the batch attempt claim and its two permission queries; `pushAttemptTransaction()` is used only by the batch outcome journal. Existing Redis getter/setter/guard signatures and ordinary database query/transaction signatures are unchanged. The database log-redaction fake now supplies a fake health pool, retaining its recovery/privacy assertions.

The shared `runsBackgroundJobs()` signature is unchanged; draining now refuses role admission. Its complete production caller inventory is below. Available plain suites for these callers are included in the requested or additional run; callers covered only by integration tests receive the fake timer/lifecycle coverage in this story, with integration execution explicitly unverified.


```text
services/api/src/database/name-key-backfill.service.ts
services/api/src/database/several-backfill.service.ts
services/api/src/media/image-derivatives.service.ts
services/api/src/media/legacy-media-migration.service.ts
services/api/src/media/orphan-cleanup.service.ts
services/api/src/modules/analytics/analytics.service.ts
services/api/src/modules/audit/audit-delivery.service.ts
services/api/src/modules/calendar/birthday.service.ts
services/api/src/modules/calendar/calendar-audience-reresolve.service.ts
services/api/src/modules/calendar/calendar-delivery.service.ts
services/api/src/modules/calendar/calendar-recurrence.service.ts
services/api/src/modules/calendar/shraddha.service.ts
services/api/src/modules/change-requests/family-add.service.ts
services/api/src/modules/community/community-reel-worker.service.ts
services/api/src/modules/families/connections.service.ts
services/api/src/modules/family-code-join/family-code-join-reminders.service.ts
services/api/src/modules/genealogy/link-sample-review.service.ts
services/api/src/modules/genealogy/link.service.ts
services/api/src/modules/newcomers/newcomers.service.ts
services/api/src/modules/notifications/notification-dispatcher.service.ts
services/api/src/modules/profile/account-deletion.service.ts
services/api/src/modules/profile/profile.service.ts
services/api/src/modules/retention/retention.service.ts
```

Changed files (including the three new regression suites):

```text
docs/redesign/DRAIN-91.md
services/api/src/database/database.service.ts
services/api/src/database/name-key-backfill.service.ts
services/api/src/database/several-backfill.service.ts
services/api/src/health/health.controller.ts
services/api/src/main.ts
services/api/src/main.worker.ts
services/api/src/media/image-derivatives.service.ts
services/api/src/media/legacy-media-migration.service.ts
services/api/src/media/orphan-cleanup.service.ts
services/api/src/modules/audit/audit-delivery.service.ts
services/api/src/modules/calendar/birthday.service.ts
services/api/src/modules/calendar/calendar-audience-reresolve.service.ts
services/api/src/modules/calendar/calendar-delivery.service.ts
services/api/src/modules/calendar/calendar-recurrence.service.ts
services/api/src/modules/calendar/shraddha.service.ts
services/api/src/modules/change-requests/family-add.service.ts
services/api/src/modules/chat/chat.gateway.ts
services/api/src/modules/chat/index.ts
services/api/src/modules/families/connections.service.ts
services/api/src/modules/family-code-join/family-code-join-reminders.service.ts
services/api/src/modules/newcomers/newcomers.service.ts
services/api/src/modules/notifications/fcm-push.provider.ts
services/api/src/modules/notifications/notification-dispatcher.service.ts
services/api/src/modules/notifications/push-batch.service.ts
services/api/src/modules/notifications/push-provider.interface.ts
services/api/src/platform/runtime/drain.ts
services/api/src/platform/runtime/process-role.ts
services/api/src/redis/redis.service.ts
services/api/test/database-log-redaction.spec.ts
services/api/test/drain-91-database.spec.ts
services/api/test/drain-91-entrypoint.spec.ts
services/api/test/drain-91.spec.ts
```
