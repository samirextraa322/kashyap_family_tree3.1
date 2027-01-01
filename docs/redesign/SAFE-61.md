# SAFE-61 — defensive review of release 60

Branch: `agent/SAFE-61`; reviewed base `fac75094`. Work stays in the supplied checkout; no commit, push, deployment, install, dependency change, migration or live-setting change. Read `SETTINGS-REVIEW.md` first; its completed body-limit, CORS, cookie, background-job and pilot-setting work is retained, not reimplemented. No external lookup or secret file was used. This is a source review with the runtime checks below, **not approval for real-family rollout**.

## 1. Workflows

Done: all seven workflows now deny token permissions at workflow level. Each checkout/build job receives only `contents: read`; the result-only job receives none. Reusable preview calls and their called jobs retain the read permission needed to check out source. No write, OIDC, issue or PR permissions are granted.

Done by the manager with the GitHub API on 1 January 2027: all nine third-party actions are pinned to the full commit their version tag pointed to, with the exact version as a comment. To update one, look up the new commit in its own repository first.

Regression: `safe-61-workflows.spec.ts` checks all workflows' deny-by-default/job permissions; the old workflow files fail eight assertions. It also refuses any third-party action that is not pinned to a full commit.

## 2. Database TLS

The existing `DB_SSL_CA_FILE` support already enables certificate and hostname verification. Added rejection of **all pg URL TLS overrides**, including URL-encoded query names, rather than only literal `sslmode`. Read failures now yield static setting-only messages, never paths, certificate contents or underlying filesystem error text. The journal pool inherits the same connection configuration.

Startup now warns `DATABASE_TLS_UNVERIFIED` whenever verification is not explicitly configured through the CA option. Existing URL-based pilot TLS continues as configured. A deployed startup also warns when the pilot policy is selected. New `REAL_PRODUCTION` defaults off; `true` requires `NODE_ENV=production` and `DB_SSL_CA_FILE`. The actual connection then checks the supplied CA, and refuses URL TLS overrides. Nothing enables this switch or changes the running test server.

**Open — high:** owner must obtain the provider CA through the existing documented process, remove URL TLS options when selecting the CA option, test a verified connection, and explicitly select `REAL_PRODUCTION=true` for real production. Do not change the pilot settings as part of this patch. A successful certificate handshake has not been established here; the new tests use a mocked pool.

## 3. Guessing and flooding

| Surface | Existing storage/control | This change / remaining gap |
| --- | --- | --- |
| Public sign-in admission | Redis `OtpIngressGuard`, 60/address/minute; skipped only in synthetic test mode | Preserved. Trusted Express address; verify deployed proxy hops. |
| Phone OTP | Redis atomic issue/verify budgets and bounded attempts; explicit development-only fallback | Preserved. |
| Email sign-in / password recovery | Redis email resend, destination/account budgets, five challenge attempts; recovery uses a fresh email sign-in before setting a password | Preserved; no separate forgotten-password endpoint found. |
| Password guessing/change | Redis, ten attempts/15 minutes; unavailable Redis refuses authentication | Preserved. |
| Family-code entry | Redis wrong-code budgets already exist; HTTP preview admission was process-local | **Moved preview HTTP admission to Redis**, keeping 15/address/minute. |
| Signed-out QR open/ask/finish/stop | Database one-use/expiry state; HTTP counters were process-local | **Moved signed-out QR controller HTTP counters to Redis**, preserving each route's declared limit (10/5/60/20 per minute). The availability GET also uses distributed admission. Member-only QR routes retain local HTTP counters. |
| Uploads | Process-local global HTTP throttle; route byte/part limits and scanner/media pipeline | **Open — medium:** no distributed account upload/byte budget. |
| Community posting/comments | Process-local global HTTP throttle; transactional database report quota | **Open — medium:** no distributed per-account posting budget. |
| Chat HTTP sending | Process-local global HTTP throttle; database eligibility, block/report/participant rules | **Open — medium:** no distributed per-account send budget. |
| Chat sockets | Process-local total/pending-address/member caps and slow-consumer handling | **Open — medium:** limits multiply with server count; Redis signalling does not make these caps distributed. |

The two migrated admission limits protect secret-bearing flows; password and OTP limits were already distributed. Both use the existing `RedisService.eval`, with atomic increment/expiry and hashed route/address keys. They never put a raw address, family code or token in these new keys or logs. A disconnected, rejected, malformed or stalled Redis response yields a generic 503 within one second; there is no fresh per-process guessing allowance during an outage. Other HTTP routes retain the existing local storage, and health probes keep their skip behavior. Counters use fixed windows; a boundary burst remains possible. Retries can count conservatively after a timeout.

**Open — medium:** choose the availability tradeoff for QR/code entry during Redis outages, and provide separate Redis databases/instances for environments: the new hashed keys have no environment prefix. An edge request/connection/byte budget and per-account distributed write budgets remain needed before scale-out. Do not trust arbitrary forwarded IP headers.

## 4. Ten personal-data routes

`safe-61-personal-routes.integration.spec.ts` uses the existing two-family fictional fixture and real application guards/repositories. The photo control first creates a ready thumbnail through the existing image pipeline. Each route has a successful same-family author/member control, then probes another family's member, a half-approved join requester, a globally suspended (blocked) account, a revoked access session of the otherwise authorized member, and no token. Each denied response must be 401/403/404 and contain neither the target identifier nor the family's canary. “Blocked” here means global suspension, not a universal rule that a peer chat block hides every profile.

| GET route | Personal data reviewed |
| --- | --- |
| /genealogy/people/:id | Person details |
| /genealogy/people/:id/tree | Family relationships |
| /genealogy/people/:id/photo | Private photo bytes |
| /claims/:id | Claim/application details |
| /chat/conversations/:id | Participants and conversation details |
| /chat/conversations/:id/messages | Private messages |
| /calendar/events/:id | Event details |
| /calendar/events/:id/roster | Attendees |
| /calendar/events/:id/history | Organizer history |
| /community/posts/:id | Family post content |

Done by the manager on real PostgreSQL, 1 January 2027: all ten routes answer their own family's member and refuse the stranger from another family, the half-approved person, the suspended account, the ended session and the missing token, without naming anything. The Redis limit test passed on a real Redis (2/2).

## 5. API/admin headers, sizes and error text

Done: API frame policy is DENY and referrer policy is no-referrer. Admin static headers and nonce middleware also use no-referrer; admin's framework identification header is disabled. Existing admin nonce CSP, frame-ancestors, form-action, object-src and connection-origin policy remain in place. The JSON/media API still leaves document CSP off to preserve existing documentation/media behavior; it does not serve the portal. Existing parser ceilings from SETTINGS-REVIEW remain unchanged. Malformed JSON now returns a static 400 instead of echoing parser fragments; oversized bodies still return 413.

**Open — medium:** the admin `/backend` rewrite delegates upload limits to the API; no separate edge byte/concurrency limit was established. Existing multipart media limits remain. Verify CSP/hydration, private media and headers in the built deployed admin before rollout. **Open — medium:** legacy Redis/bootstrap/migration failure paths still log underlying error messages/stacks; review centralized log access and redact those paths before accepting real-family data. This patch sanitizes CA-read and new limiter failures, not every historical log path.

## Validation and hand-off

- Four new unit suites: workflow permissions, TLS/pilot policy/URL overrides/redaction, selected distributed counters/failure deadlines/application wiring, and actual Helmet/parser middleware plus admin configuration. **30 new assertions pass** (8 workflow, 11 TLS, 8 limiter, 3 headers/parser).
- Before/after evidence: a separate `/tmp` source-only harness overlaid the original HEAD files, leaving this checkout and running server alone. **24 assertions fail and six new-limiter component checks pass against that old wiring**; all changed behaviors have an old-code failure. The six component checks exercise the new storage implementation, which has no preexisting implementation to restore. Old-run log: `/tmp/kft-safe61-old-regression.log` (local, disposable).
- Final combined security/architecture run: **11 suites, 55 tests pass**. All seven architecture suites pass: 25 tests; no baseline updated. Neighbor suites passed: app-config, hosted-services-config, database-ssl-config, settings-database, settings-review, password-auth, chat-socket-cap.
- Normal and strict API typechecks and admin typecheck pass. Existing generated contracts rebuilt with the installed compiler to resolve stale local declarations; no package source or dependency edited.
- `http-security.spec.ts`: two non-socket assertions pass, three HTTP assertions blocked by socket-listen EPERM. No alternate listener or elevated retry. The separate socket-free Helmet/parser tests pass.
- Database/real Redis checks remain for the manager: `safe-61-personal-routes.integration.spec.ts`, `safe-61-redis.integration.spec.ts`; neighboring database suites: `settings-database.integration.spec.ts`, `database-pool-recovery.integration.spec.ts`, `qr-join.integration.spec.ts`, `family-code-join.integration.spec.ts`, `family-code-join-surface.integration.spec.ts`, `auth-security-regressions.integration.spec.ts`, `password-auth.integration.spec.ts`. Run only through the manager's prescribed disposable runner, not against the running test server.
- Admin lint cannot run without configuring ESLint (the existing command prompts interactively). No config or dependency was added. `next build --no-lint` passed: compiled, typechecked and generated all 46 static-page steps; this does not replace a deployed browser/CSP smoke test.

Manager command (from this checkout; no credentials in arguments):

```sh
API_DIR="$PWD/services/api" ~/.cache/kft-heavy.sh ~/.cache/kft-pg/dbtest.sh 'safe-61-(personal-routes|redis).integration.spec.ts'
```

Owner decisions before real families: verified action SHAs; production CA/TLS and explicit production-policy selection; acceptance and execution of the privacy/Redis/HTTP release gates; distributed write/edge budgets and outage behavior; isolated Redis environments; log redaction/access. Pilot authentication/MFA and open product/cultural decisions remain the owner's existing decisions, unchanged here.

Changed scope: all seven `.github/workflows/*.yml`; `apps/admin/next.config.js` and `src/middleware.ts`; API `app.module.ts`, database service/pool helper, platform config/config module/security helpers, Redis module/new guessing storage; `http-security.spec.ts` and six new SAFE-61 test files; this report. Shared `app.module.ts` and CI files are called out explicitly. No commits or SHAs were created. The preexisting untracked Windows-style pnpm-store directory was left alone.

Shared-helper caller inventory (source/tests; remaining HTTP/database callers cannot be certified while their runners are blocked):

- `services/api/src/app.module.ts`
- `services/api/src/database/database.service.ts`
- `services/api/src/database/pool-config.ts`
- `services/api/src/main.ts`
- `services/api/src/modules/calendar/calendar-recurrence.controller.ts`
- `services/api/src/modules/claims/person-invitations.controller.ts`
- `services/api/src/platform/config/app-config.module.ts`
- `services/api/src/platform/config/app-config.ts`
- `services/api/src/platform/security/app-throttler.guard.ts`
- `services/api/src/platform/security/http-security.ts`
- `services/api/src/platform/security/request-settings.ts`
- `services/api/test/access-invites.spec.ts`
- `services/api/test/analytics.spec.ts`
- `services/api/test/app-config.spec.ts`
- `services/api/test/birthday-policy.spec.ts`
- `services/api/test/birthdays.integration.spec.ts`
- `services/api/test/calendar-reminder-edges.integration.spec.ts`
- `services/api/test/chat-break-glass.integration.spec.ts`
- `services/api/test/chat-push.spec.ts`
- `services/api/test/community-auto-publish.spec.ts`
- `services/api/test/community-reactions.spec.ts`
- `services/api/test/email-auth.spec.ts`
- `services/api/test/family-import-journey.integration.spec.ts`
- `services/api/test/family-import-v2.integration.spec.ts`
- `services/api/test/family-suggestions.integration.spec.ts`
- `services/api/test/family-suggestions.spec.ts`
- `services/api/test/hosted-services-config.spec.ts`
- `services/api/test/http-security.spec.ts`
- `services/api/test/import-promotion.integration.spec.ts`
- `services/api/test/import-reimport-undone.integration.spec.ts`
- `services/api/test/person-photo.integration.spec.ts`
- `services/api/test/process-role.spec.ts`
- `services/api/test/push-batch.spec.ts`
- `services/api/test/relative-invitations.spec.ts`
- `services/api/test/render-blueprint.spec.ts`
- `services/api/test/settings-http.spec.ts`
- `services/api/test/settings-review.spec.ts`
- `services/api/test/several-families-config.spec.ts`
- `services/api/test/several-family-context.spec.ts`
- `services/api/test/several-family-jwt.spec.ts`
- `services/api/test/several-feed.spec.ts`
- `services/api/test/several-journey.integration.spec.ts`
- `services/api/test/shraddha.integration.spec.ts`
- `services/api/test/support/privacy-app.ts`

## REVSAFE-61 review findings (1 January 2027)

Reviewed directly from the files in this checkout; no commit, push, deploy, install, or bypass of sandbox restrictions.

### Real fault repaired
1. **0-second `Retry-After` at fixed-window expiry (`services/api/src/redis/guess-throttler.storage.ts`).** When Redis returned `PTTL = 0` on a blocked request (`totalHits > limit`), `Math.ceil(remaining / 1000)` produced `timeToExpire = 0` and `timeToBlockExpire = 0`, sending `Retry-After: 0` (unlike `OtpIngressGuard` and `FamilyCodeJoinService`, which clamp to `>= 1`). Changed to `Math.max(1, Math.ceil(remaining / 1000))`.
   - Regression test added in `services/api/test/safe-61-throttling.spec.ts` (`reports at least a 1 second Retry-After when blocked right on the window boundary`).
   - Failed before fix (`expected { timeToBlockExpire: 1, timeToExpire: 1 }`, received `{ timeToBlockExpire: 0, timeToExpire: 0 }`); passes after fix.

### Verified non-faults and remaining operational notes
1. **Shared Redis guessing limits (`guess-throttler.storage.ts`, `app-throttler.guard.ts`).**
   - Redis absent at startup: `RedisService.onModuleInit()` already refuses to boot in `NODE_ENV=production` / `staging` (pre-existing, so free Render requires `REDIS_URL` to start).
   - Redis disconnects or stalls mid-request: `isReady()` checks `status === 'ready'` (immediate 503), and stalled `eval` calls time out at 1000 ms with generic 503 (never hang, never fail open/unlimited). Verified in Node that `Promise.race` already handles a late `eval` rejection without `unhandledRejection`.
   - Keys and households: `AppThrottlerGuard` runs as `APP_GUARD` before `JwtAuthGuard`, so `POST /family-code-join/preview` (15/min) and `QrJoinController` are keyed by IP only (behind `TRUST_PROXY=1` on Render). Note: `POST /qr-join/finish` (60/min/IP, pre-existing) is polled every 2 s per phone, so 3+ phones on one house Wi-Fi/CGNAT hit 429; `qr_scan_screen.dart` `_look()` treats 429 as transient and keeps polling instead of showing wait time. `GET /qr-join` is an availability probe now gated by Redis; on 503 the app hides the QR option without blocking email/password sign-in.
   - Logging/UX notes: `GuessThrottlerStorage` logs no static warning on silent 1 s timeout (only `RedisService` logs error events), and its 503 body has no `errorCode` or `messageNepali` (mobile `friendlyError` still shows generic Nepali/English 5xx text).
   - Cross-origin admin note: `main.ts` CORS does not expose `Retry-After` (not an issue for mobile or `/backend` same-origin proxied admin).
2. **`REAL_PRODUCTION` / database TLS.** `NODE_ENV=production` without `REAL_PRODUCTION` and without `DB_SSL_CA_FILE` still boots with the existing `?uselibpqcompat=true&sslmode=require` URL (`realProduction: false`, `databaseSsl()` returns `undefined`), logging `REAL_PRODUCTION is off` and `DATABASE_TLS_UNVERIFIED`. All 7 `pg-connection-string@2.14.0` TLS URL options (`ssl`, `sslcert`, `sslkey`, `sslrootcert`, `sslmode`, `sslnegotiation`, `uselibpqcompat`) are rejected (including percent-encoded names) when `DB_SSL_CA_FILE` is set.
3. **Headers (`no-referrer`, `X-Frame-Options: DENY`).** `cookieOriginMiddleware` checks `Origin` (not `Referer`), and `Referrer-Policy: no-referrer` never strips `Origin`. Native mobile endpoints reject requests bearing `Origin` or `Referer` as intended. Photos and admin downloads use `fetch` + `Authorization` + `Blob` (no `iframe`/`embed`/`object` in `apps/admin/src/`), and the mobile family-book PDF is built locally. Safe for portal sign-in, photos, PDF/downloads, and released apps 57–60.
4. **Static 400 and workflows.** Malformed JSON (`entity.parse.failed`) returns static 400 `'Request body is not valid JSON'`; `entity.too.large` returns 413. All 7 workflows set `permissions: {}` at workflow level, scope checkout/build jobs to `contents: read` (`fast-result` has `{}`), and pin every third-party `uses:` line to a 40-hex commit SHA with `# v...`. `internal-preview.yml` retains `contents: read` and `environment: internal-preview` for signed APK builds; no Vercel/Render deploy jobs exist in workflows.

### Checks run and sandbox refusals
- Passed via `~/.cache/kft-heavy.sh`: `safe-61-throttling`, `safe-61-tls`, `safe-61-headers`, `safe-61-workflows`, `render-blueprint`, `settings-review`, and all 7 `test/architecture` suites (**13 suites, 79 tests passed**; used `--cacheDirectory` in scratch dir because `/tmp/jest_rs` is read-only in sandbox).
- Passed via `~/.cache/kft-heavy.sh`: API `tsc --noEmit -p tsconfig.json` and `tsc --noEmit -p tsconfig.strict.json`.
- **Blocked by sandbox (not bypassed):**
  - `git diff fac75094..HEAD` failed: `.git` gitfile points outside this checkout (`/home/none/Documents/Jyphra_Projects/bansawali app/kashyap_family_tree/.git/worktrees/kft-WHO`).
  - `API_DIR=... ~/.cache/kft-heavy.sh ~/.cache/kft-pg/dbtest.sh 'safe-61-(personal-routes|redis).integration.spec.ts'` failed: `Read-only file system` on `/home/none/.cache/kft-pg/log` and `/tmp/jest_rs`. Re-run outside the sandbox after this edit if desired (only the 1-line `Math.max(1, ...)` floor changed in `guess-throttler.storage.ts`).
