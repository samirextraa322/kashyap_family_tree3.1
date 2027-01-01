# GUARD-70: settings to have in place before the first real family

With `REAL_PRODUCTION=true` the server now refuses to start until the list below is met, and names everything that is wrong in one go. It names settings, never their values. With `REAL_PRODUCTION` not set or `false` (today's test server) nothing changes.

To see the list without starting the server, with the server's settings in the environment (it does not read `.env` files):

- built server: `node dist/platform/config/check-real-family.command.js`
- development copy: `pnpm --filter @kashyap/api check:real-family`

It prints `ready` and `missing` lines and exits with 0 only when everything is ready. It opens no connection, so it cannot tell whether a password or key really works.

**Owner** = supplies the account, address, secret or decision. **Builder** = sets it on the server.

| Setting | Must be | What it protects | Who |
| --- | --- | --- | --- |
| `REAL_PRODUCTION` | `true`, last, after the rest | Turns these checks on | Owner decides, builder sets |
| `NODE_ENV` | `production` | Strict safety rules | Builder |
| `DB_SSL_CA_FILE` | the database provider's certificate file; no TLS options in `DATABASE_URL` | Nobody can pose as the database | Owner gets it, builder sets |
| `DATABASE_URL` (or `DB_HOST`, `DB_USER`, `DB_PASSWORD`, `DB_NAME`) | a database for real families only | Real data kept apart from test data | Owner |
| `REDIS_URL` | `rediss://` for a Redis on another machine | Sign-in codes are encrypted on the way | Owner, builder |
| `REDIS_KEY_PREFIX` | a name of its own, not `kashyap-staging` | Usage limits not shared with another server | Builder |
| `JWT_SECRET`, `EMAIL_OTP_HASH_KEY`, `ACCESS_INVITE_HASH_KEY`, `MEDIA_HMAC_SECRET` | own random secrets, 32+ characters | Nobody can forge sign-ins, codes, invitations or photo links | Builder makes, owner keeps |
| `MFA_ENCRYPTION_KEY` | 32 random bytes in base64 | Admins' second sign-in secrets | Builder makes, owner keeps |
| `AUTH_ADMIN_MFA_ENFORCED` | not `false` | A stolen admin email is not enough | Builder; each admin sets up the app |
| `AUTH_ACCESS_INVITES_ENFORCED` | `true` | Only invited people join | Owner decides, builder sets |
| `AUTH_EMAIL_PILOT_ENABLED` | `true` | Closes phone sign-in, which does not check invitations | Builder |
| `AUTH_EMAIL_PILOT_OPEN` | not `true` | No open test sign-up | Builder |
| `FAMILY_CODE_TREE_HIDE_MINORS` | `true` | People holding a family code do not see children's names | Owner (changes decision 23), builder |
| `CLAMAV_HOST`, `CLAMAV_PORT` | a running virus scanner; a valid port | Harmful files are stopped | Owner pays for hosting, builder |
| `MALWARE_SCAN_DEV_HEURISTIC_ONLY` | not `true` | Files are really scanned | Builder |
| `EMAIL_PROVIDER` with `RESEND_API_KEY` or `EMAIL_API_KEY` | `resend` or `brevo` with its key | Relatives receive their codes | Owner |
| `EMAIL_SENDER` | an address on your verified domain, not `@resend.dev` | Codes arrive for everyone, from you | Owner |
| `JOIN_LINK_HOST` | the real website; the app must be built with the same one | Invitation links do not lead to the test site | Owner, builder |
| `CORS_ORIGINS` | only the real `https://` portal addresses | Other websites cannot use the server from a browser | Builder |
| `MIN_APP_VERSION` | the oldest app you allow, above `0.0.0` | Old app builds are asked to update (the app does this, not the server) | Owner decides, builder |
| `MEDIA_STORAGE_BACKEND`, `MEDIA_S3_BUCKET`, `MEDIA_S3_ENDPOINT` | `s3`, a private bucket, `https://` | Photos are stored privately | Owner, builder |
| `MEDIA_REQUIRE_BUCKET_VERSIONING` | `true`, with versioning on in the bucket | A deleted or overwritten photo can be recovered | Owner, builder |
| `SEED_ADMINS` | not `true` | No made-up administrators | Builder |
| `API_DOCS_ENABLED` | not `true` | The API is not described to strangers | Builder |
| `AUTH_DEV_LOGIN_ENABLED`, `USE_PG_MEM`, `ALLOW_IN_MEMORY_AUTH_FALLBACK`, `SIMULATE_SCANNER_FAILURE` | not `true` (already refused in production) | No test back doors | Builder |

## Not checked, on purpose

- `ALLOW_SIMULATED_NOTIFICATIONS`: production ignores it.
- `AUTH_EMAIL_PILOT_ALLOWLIST`: not used once invitations are enforced.
- `RENDER_SERVICE_NAME`: only matters with the scanner exception, which is refused here.
- `TRUST_PROXY`: the right number depends on the hosting; check it by hand.
- `SEED_REFERENCE_BRANCHES`: adds the first family's branches; a data choice, not a protection.
- Feature switches (analytics, reels, calls, minimum age, retention and the like): each is its own owner decision.

## Still needs a person

The list cannot check that the scanner answers, the email domain is verified, the bucket is private, admins have set up their authenticator, backups restore, or the app was built with the same `JOIN_LINK_HOST`.
