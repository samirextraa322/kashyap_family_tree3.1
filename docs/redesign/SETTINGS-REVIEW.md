# Settings review — agent/SEVERAL

Source review only; no live server or secret files inspected. Render's blueprint uses `NODE_ENV=production`, `DB_POOL_MAX=4`, the Resend email pilot, open email testing, and `AUTH_ADMIN_MFA_ENFORCED=false`. `infra/render/README.md` specifies the Vercel `/backend` proxy and exact admin CORS origin. Those owner decisions, password sign-in and pilot SMS bypass stay intact.

| Finding | Result |
| --- | --- |
| 1 | One Render notification lane; default one when the main pool is at most four. Ordinary HTTP checkouts get PostgreSQL `statement_timeout=15000`, reset before reuse (destroy connection if reset fails). Startup/migrations, background jobs, genealogy imports, retention, media operations and exports keep their budgets. Main 4 + lazy journal 2 = **6 connections/process**, up to **12 during a two-process roll**; pooler capacity must cover both. Journal keeps its own 10-second read deadline. |
| 2 | Staging now shares production cookie security, Redis failure/FLUSHALL rules, localhost CORS restrictions, notification simulation restrictions and real SMS selection/guards. MFA policy is deliberately unchanged; the email pilot still starts without SMS credentials. No new required secret or authentication gate. |
| 3 | JSON defaults to 256 KB; 16 MB only on confirmed POST inline attachment/picture routes, including both profile aliases, claim evidence, family pictures, calendar photos, cultural pictures, community media and legacy chat attachments. Explicit 413 errors. Reviewed source mapped to released builds 50, 52–56 (51 failed); their upload contracts remain. **Build 57 has no source mapping in this checkout: binary compatibility remains unverified.** |
| 4 | Shared channel/typing namespace uses explicit DB_NAME, then URL database path, then the existing development database name. No undefined placeholder or compatibility publication to an unsafe namespace. Rolling safety requires the predeploy step below. |
| 8 | Explicit preview `false` is permitted; enabled/missing-value preview flags still fail closed. Malformed base64 gives a clear build error. Matching Python native guard updated. No shrinking changes. |
| 9 | Checked-in Gradle heap/metaspace/code cache: 3 GB / 1 GB / 256 MB. Removed CI rewrite, preview workflow override and USB script's uncommitted-memory exception. USB builds require committed source. |
| 10 | All six omitted switches validate at startup; errors name the setting and require true/false. Existing unset/empty handling stays; blueprint/docs use supported lowercase values. No switch enabled. |
| 11 | Corrected reaction visibility and email-provider comments only; defaults unchanged. |
| 13 | Docker admin accepts `/backend` with an explicit valid HTTPS `ADMIN_API_ORIGIN`, supplied in build and runtime stages. Direct HTTPS builds remain valid. |
| 14 | HTTP and chat share the same configured CORS policy and local defaults. Server ping every 30 seconds, terminate after a missed pong, clear timer on close. |

Findings 5, 6, 7, 12 and 15 excluded as requested. No migrations, dependency changes, installs, commits, pushes or deployments.

## Manual Render changes (before deploying)

- Set **PUSH_MAX_PARALLEL_BATCHES=1**; blueprint source changes do not update an existing dashboard automatically.
- Set **DB_NAME** to one stable, environment-specific chat namespace on this URL-only service. Keep **DATABASE_URL** unchanged: pg takes its actual database from that URL. First restart the **existing server version** with DB_NAME and wait until every old process has that value; only then roll out the new code. Both versions then use identical safe channel and typing keys. Do not reuse the namespace between environments sharing Redis.
- Preserve existing **CORS_ORIGINS** as the exact Vercel admin origin and **NODE_ENV=production**, **AUTH_ADMIN_MFA_ENFORCED=false**, email-pilot/provider and password settings. These are preservation checks, not new required changes. Do not rotate credentials. No other Render setting must change for this patch.

Validation: normal and strict API typechecks pass; **28 API unit/architecture files, 229 tests pass**, run one file at a time through the prescribed heavy runner; both Python script files pass (5 tests). All seven architecture files pass, without baseline changes. `git diff --check` passes. Shared workflow edits: `.github/workflows/ci.yml` and `dev-preview.yml`.

Before/after evidence: the first old-code run failed 11 config/namespace/cookie/Redis/Gradle assertions. Additional restored-HEAD runs failed the request SQL deadline, heartbeat, staging SMS, two staging notification assertions, Docker proxy validation, preview-false acceptance and USB source-policy tests; forward unit/script runs pass. Tests retain enabled-preview rejection and committed-source protection. HTTP old/forward execution could not be established locally: `settings-http.spec.ts` and existing `cookie-origin.spec.ts` were refused by socket-listen EPERM. The prescribed PostgreSQL run of `settings-database.integration.spec.ts` was blocked by a read-only runner log and connect EPERM. No alternative runner, socket path, or elevated retry was used. These HTTP/413/CORS and real database checks, remaining caller integrations, and native Gradle/Docker image validation remain for GitHub. No install or image/native build was attempted. Build-57 binary/source mapping remains missing.
