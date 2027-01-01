# LOGIN-63: password sign-in statements

Baseline: warm connections, existing role, no pending deletion, invite enforcement off
(the fixture pinned in speed-59-counts.json). In execution order:

1. PasswordAuthService.login: SELECT email identity joined to account; obtain hash and initial account state.
2. UserRepository.findById: SELECT account; load session response fields and recheck account.
3. UserRepository.getUserRoles (createVerifiedSession): SELECT roles and branches; token authority.
4. DatabaseService.transaction: BEGIN session transaction.
5. AuthService.cancelPendingDeletion: SELECT deletion_effective_at FOR UPDATE; serialize grace-period cancellation.
6. SessionRepository.createSession: INSERT user_sessions RETURNING; persist refresh token hash and device.
7. AuditOutboxRepository.recordAuditIntent: INSERT LOGIN intent; durable login evidence.
8. DatabaseService.transaction: COMMIT session and intent.
9. AuditOutboxRepository.processOutboxEntry / DatabaseService.transaction: BEGIN delivery transaction.
10. processOutboxEntry: SELECT audit_outbox FOR UPDATE; lock and recheck delivery status.
11. processOutboxEntry: SELECT audit_logs by outboxId; prevent duplicate delivery.
12. AuditRepository.appendAuditLog: SELECT pg_advisory_xact_lock; serialize audit chain append.
13. appendAuditLog: SELECT chain head and normalized IP; prepare canonical hash input.
14. appendAuditLog: INSERT audit_logs RETURNING; append immutable chained record.
15. AuditOutboxRepository.markProcessed: UPDATE audit_outbox; mark delivered.
16. DatabaseService.transaction: COMMIT delivery transaction.
17. PasswordAuthService.login / recordAuditIntent: INSERT PASSWORD_LOGIN_SUCCEEDED intent (previously outside session transaction).

SET/RESET statement_timeout: DatabaseService.getClient sends one on a new physical
connection or deadline change, before its first statement; none in this warmed
17-statement baseline. BEGIN/COMMIT above are counted. There is no last-login
update in this code/schema. Pending deletion adds an UPDATE and cancellation
intent; a missing role adds assignment statements; enforced invites add their read.

Callers of createVerifiedSession: phone OTP (AuthService.verifyOtp), email code/link
(EmailAuthService.verify), DevLoginService.login, QrJoinService, and direct member
test setup. SessionIssuer declares its public signature. Refresh uses its own
transactional rotation in AuthService.refreshToken, not createVerifiedSession.

Implementation: password login speculates findById alongside the invite-then-session roles
read lane and exactly one unchanged scrypt. Two read lanes
bound this to two connections. Every rejection performs the same reads in the same
lanes and waits for all of them before its generic rejection intent. The password
session transaction uses BEGIN, one CTE statement (account lock/state and the
checked password hash again, default role if needed, deletion cancellation, session, all intents), COMMIT.
LOGIN delivery uses the existing durable outbox worker, with identical intent fields.
Warm baseline: 6 statements; dependency depth 5 (identity, read lane, BEGIN, CTE,
COMMIT), with the speculative reads hidden by scrypt. An enforced invite adds
one read in its lane; a missing role adds one account lock before the CTE to
serialize first assignment across concurrent sign-ins. Cold connections add at
most two deadline SETs. No credential parameters or scrypt settings change.

## Verification and manager database runs

Unit regressions: `password-auth.spec.ts` checks all six refusal read counts/orders
and controlled scrypt/read barriers; `login-63.spec.ts` checks the shared issuer's
locked refusal, audit rollback, concurrent calls and transaction statement count.
Against HEAD production files, the first regression run failed 17 tests (restored
production files afterward); the strengthened audit-atomicity test was also
separately confirmed to fail on HEAD. Database regressions are authored but deliberately
not run by this builder.

Manager database suites: `login-63.integration.spec.ts`, `speed-59.integration.spec.ts`,
`password-auth.integration.spec.ts`, `email-auth.integration.spec.ts`,
`email-redis.integration.spec.ts`, `auth.integration.spec.ts`,
`auth-flow.integration.spec.ts`, `auth-m2-hardening.integration.spec.ts`,
`auth-security-regressions.integration.spec.ts`, `qr-join.integration.spec.ts`,
`members.integration.spec.ts`, `session-management.integration.spec.ts`.

New database test names (all prefixed LOGIN-63):
- warm success has six statements, five dependency stages and two connections at most;
- rejection paths have identical answers, four statements and read barriers;
- refuses an account suspended / password changed / deleted / inactive during scrypt after speculative reads;
- PASSWORD_LOGIN_SUCCEEDED audit insertion failure rolls back the session and deletion cancellation;
- simultaneous sign-ins both commit complete evidence (existing role: true / false);
- cancels grace-period deletion with the same response and audit fields.

Changes are limited to auth production code, auth tests, the count fixture and this
document. No shared module/config/lockfile, schema, crypto parameters or flags changed.
No database runs, commit, push or merge were performed.

Final local checks (all heavy commands through ~/.cache/kft-heavy.sh):
normal and strict TypeScript checks passed; focused unit/caller plus architecture
checks passed 15 suites, 127 tests. git diff --check passed. The six-statement pin
is a target awaiting the manager's real PostgreSQL run, not a new live measurement.

Review correction: a session ended meanwhile no longer refuses a sign-in. Every ordinary refresh ends the old
session, so a right password could have been called wrong, and locking all sessions could deadlock with that refresh.
The write checks instead that the verified password hash is still the current one. A passed deletion day keeps its
own answer (403 ACCOUNT_DELETED), only after the right password.
