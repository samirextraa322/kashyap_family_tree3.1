# CONFIG-97: a wrong setting is found at start

The server now names, at start, each setting which would otherwise fail later. Lines name the setting and never its value:

```
SETTING_CHECK CHAT_SOCKET_MAX_CONNECTIONS: is not a whole number from 100 to 20000; 500 is used instead
SETTINGS on: ... | off: ... | to look at: 1 (CHAT_SOCKET_MAX_CONNECTIONS)
```

- **Test server:** these are warnings. The one new stop is `EMAIL_PROVIDER=capture` with `NODE_ENV=production`; the test server uses `resend`.
- **`REAL_PRODUCTION=true`:** they also stop the start, except the push settings, because chat and the app work without push.

## Already true before this change

The job assumed that `True`, ` true`, `1` and `yes` were silently off. In the code they were not: app-config.ts already **stopped the start** for any listed switch which was not `true`, `false` or empty, and every switch the API reads is listed. Numbers read through AppConfig (ports, `PUSH_*`, `RL_*`, `THROTTLE_*`, `CHAT_*_SECONDS`, `NOTIFICATION_*`, `DB_POOL_MAX`, `MIN_AGE_YEARS`, `ANALYTICS_RETENTION_DAYS`) also already stopped it. None of that changed.

What changed for switches: they are all read through `platform/config/env-read.ts`, so one spelling means one thing in every file.

## Table

"Same" means the behaviour is as before and no line is added.

| Setting | Wrong value | Before | Now, test server | Now, REAL_PRODUCTION |
| --- | --- | --- | --- | --- |
| any switch | `True`, ` true`, `1`, `yes` | stops | same | same |
| `EMAIL_PROVIDER` | `capture`, `NODE_ENV=production` | starts, silently uses Brevo | **stops** | stops (already did) |
| `EMAIL_PROVIDER` | `capture`, `NODE_ENV=staging` | starts, silently uses Brevo | warns | stops (already did) |
| `REPORT_QUOTA_PER_HOUR` | not 1-1000 | silently 20 | warns, 20 | stops |
| `CHAT_SOCKET_MAX_CONNECTIONS` | not 100-20000 | silently 500 | warns, 500 | stops |
| `CHAT_CALL_PARTICIPANT_LIMIT` | not 2-50 | calls refused when used | warns, same | stops |
| `FCM_SERVICE_ACCOUNT_JSON` with `PUSH_PROVIDER=fcm` | missing or unusable | silent; no push | warns once | warns once |
| `PUSH_TOKEN_KEYS_JSON` / `PUSH_TOKEN_ACTIVE_KEY_ID` | unusable, or missing with `fcm` | phones cannot register | warns once | warns once |
| `PUSH_PROVIDER` | `gateway` on a deployed server | delivery fails later | warns | warns |
| `IMPORT_CONTACTS_ENCRYPTION_*` | supplied but unusable | import fails when used | warns | stops |
| `MFA_ENCRYPTION_KEY`, `NODE_ENV=production` | not 32 bytes in base64 | admin second step fails when used | warns | stops (already did) |
| `RESEND_API_KEY` or `EMAIL_API_KEY`, `EMAIL_SENDER` | missing | no code can be sent | warns | stops |
| `EMAIL_OTP_HASH_KEY` with `AUTH_EMAIL_PILOT_ENABLED=true` | missing | email sign-in unavailable | warns | stops (already did) |
| `QR_JOIN_ENABLED=true` without `RELATIVE_INVITES_ENABLED=true` | | silently off | warns | stops |
| `ACCESS_INVITE_HASH_KEY` with `FAMILY_CODE_JOIN_ENABLED=true` | missing or short | family codes fail | warns | stops |
| `CHAT_MEDIA_ENABLED` with `CHAT_CALLS_ENABLED=true` | not `true` | calls without sound or picture | warns | stops |
| `CHAT_LIVEKIT_URL`, `_API_KEY`, `_API_SECRET` | missing or wrong, media set up | calls fail when used | warns | stops |

Email is checked when the server is deployed, the email pilot is on, or `EMAIL_PROVIDER` is set, so an empty development machine stays quiet.

## Keeping it this way

- `test/config-97-env-reads.spec.ts` fails when code in `services/api/src` reads a switch or number around the helpers. It has two exceptions (`THROTTLE_LIMIT` in two controller decorators); the list may only get shorter.
- `config90-inventory.py` also finds reads through the helpers. Its list of names is the same before and after (219). The table inside CONFIG-90.md was not regenerated.
- `services/api/.env.example` now lists the optional numbers and the call settings.

## Tests

- `test/config-97.spec.ts` and `config-97-env-reads.spec.ts`: 22 passed; with the old `src` put back from `1a6de8e4`, all 22 failed.
- One existing GUARD-70 case was changed: `EMAIL_PROVIDER=capture` is now refused with the real-family switch off too.
- Both type checks passed. `build:packages` passed.
- Database tests matching `(health|drain|push|start)`: 9 suites, 80 tests passed.
- All plain tests (`--testPathIgnorePatterns integration`): 216 suites, 2028 tests passed on the last run. Two earlier full runs each had one failure, the first case of `settings-http.spec.ts`: the first time it was reported as past Jest's 5 second limit; the second time the message was not kept. It passed alone three times. The likely cause is compiling a larger import graph with a cold cache, which was not proved.

## Started locally

The built server, with the test server's listed settings and made-up values for the rest, on the laptop's PostgreSQL and Redis and a stand-in bucket. `/health/ready` answered 200.

```
WARN [SecurityConfig] REAL_PRODUCTION is off: pilot security policy; ...
LOG [Settings] SETTINGS on: AUTH_EMAIL_PILOT_ENABLED, AUTH_EMAIL_PILOT_OPEN, FAMILIES_START_ENABLED, FAMILIES_CONNECT_ENABLED, FAMILY_BRANCHES_ENABLED, FAMILY_CODE_JOIN_ENABLED, FAMILY_DISTANT_JOIN_ENABLED, CHAT_INLINE_ATTACHMENTS_ENABLED, PUSH_PROVIDER | off: ... | to look at: 0
```

Again with five wrong settings (`REPORT_QUOTA_PER_HOUR`, `CHAT_SOCKET_MAX_CONNECTIONS`, a push key of the wrong shape, `QR_JOIN_ENABLED` and `CHAT_CALLS_ENABLED` on alone). It started, and `/health/ready` answered 200.

```
WARN [Settings] SETTING_CHECK REPORT_QUOTA_PER_HOUR: is not a whole number from 1 to 1000; 20 is used instead
WARN [Settings] SETTING_CHECK CHAT_SOCKET_MAX_CONNECTIONS: is not a whole number from 100 to 20000; 500 is used instead
WARN [Settings] SETTING_CHECK FCM_SERVICE_ACCOUNT_JSON: is missing or is not a service account key that can be used; no phone gets a notification
WARN [Settings] SETTING_CHECK QR_JOIN_ENABLED: is on but RELATIVE_INVITES_ENABLED is not, so joining by QR code stays off
WARN [Settings] SETTING_CHECK CHAT_MEDIA_ENABLED: is not on but CHAT_CALLS_ENABLED is, so calls carry no sound or picture
LOG [Settings] SETTINGS on: ... | off: ... | to look at: 5 (REPORT_QUOTA_PER_HOUR, CHAT_SOCKET_MAX_CONNECTIONS, FCM_SERVICE_ACCOUNT_JSON, QR_JOIN_ENABLED, CHAT_MEDIA_ENABLED)
```

## Not checked

- The live server, its dashboard values, and Render itself. No secret or key file was read.
- Whether any key, password or address really works: only shapes are checked and nothing is sent.
- `REAL_PRODUCTION=true` with a started server (unit tests only).
- The worker entry point as a separate process.
- Switches read outside `services/api` (admin, mobile, scripts).
- `check:real-family` lists the new problems as `missing` lines, but the new setting names are not in its `ready` list.
