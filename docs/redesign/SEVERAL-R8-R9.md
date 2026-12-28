# SEVERAL R6–R9 hand-off

Branch: agent/SEVERAL. No commits, pushes, merges, deployment, or live migrations.

Implemented connected household content reads without cross-family writes; source-family calendar jobs, birthday/shraddha recipient projections and revocation checks; scoped recurrence authority; personal account-pair direct chats; family/event/waiting-room chat provenance; scoped group access, sockets, calls, attachments and moderation; family-specific group cleanup on leave; outbox/inbox provenance and reminder labels. FAMILY_SEVERAL_ENABLED remains off by default. Existing date calculations and ritual dates are unchanged. Migration 170 is additive and has a guarded down script. Migrations through 169 are untouched.

Validation: 11 new PostgreSQL/HTTP/socket regressions pass. An earlier seven-test version failed 5 tests against original HEAD production sources and passed after restoration. These failures covered group provenance, both connected read directions, birthdays and shraddha. The expanded switch-off parity fixture was captured before production changes and passes with identical response bodies and database statement counts. Positive/negative sockets, attachments, calls, blocking, local age checks, private-branch connected reads, role removal after authentication, connection revocation before dispatch, annual recurrence, independent family reminders and leave cleanup are covered.

45 targeted unit/architecture files passed; 78 neighbour integration files passed, including migration 170 and upgrade/full rollback. Three accidentally selected architecture support files were rejected by Jest as non-test files; they are excluded from passing-suite counts. No architecture baseline was changed. No full suite or speed benchmark was run. All heavy commands used the supplied wrapper sequentially.

Not done: activation, deployment, mobile/admin UI, R10–R18 release gates, production-data migration, and an exhaustive proof of every possible concurrency interleaving. The role-change regression validates revocation after authentication; it is not an exhaustive concurrent role-insertion/deletion matrix. Keep the switch off pending supervisor review and later release gates.

Next step: supervisor review of migration 170 and the implementation, then CI and staging verification with fictional families. No commit SHA exists because the owner explicitly prohibited commits.

Files changed/added:

- `services/api/src/common/family/request-place.ts`
- `services/api/src/database/repositories/audit-outbox.repository.ts`
- `services/api/src/database/repositories/families.ts`
- `services/api/src/database/repositories/family-door.ts`
- `services/api/src/modules/auth/family-wall.ts`
- `services/api/src/modules/calendar/birthday-eligibility.ts`
- `services/api/src/modules/calendar/birthday.service.ts`
- `services/api/src/modules/calendar/calendar-audience-presets.ts`
- `services/api/src/modules/calendar/calendar-audience-reresolve.service.ts`
- `services/api/src/modules/calendar/calendar-delivery.service.ts`
- `services/api/src/modules/calendar/calendar-eligibility.ts`
- `services/api/src/modules/calendar/calendar-late-claimer.ts`
- `services/api/src/modules/calendar/calendar-recurrence.service.ts`
- `services/api/src/modules/calendar/calendar.service.ts`
- `services/api/src/modules/calendar/event-photos.service.ts`
- `services/api/src/modules/calendar/shraddha-eligibility.ts`
- `services/api/src/modules/calendar/shraddha.service.ts`
- `services/api/src/modules/chat/chat-attachments.service.ts`
- `services/api/src/modules/chat/chat.gateway.ts`
- `services/api/src/modules/chat/chat.service.ts`
- `services/api/src/modules/chat/direct-chat-safety.ts`
- `services/api/src/modules/chat/event-chat-members.ts`
- `services/api/src/modules/chat/index.ts`
- `services/api/src/modules/community/community-audience.ts`
- `services/api/src/modules/community/community.service.ts`
- `services/api/src/modules/notifications/notification-dispatcher.service.ts`
- `services/api/src/modules/notifications/notification-inbox.service.ts`
- `services/api/src/modules/notifications/push-batch.service.ts`
- `services/api/test/fixtures/several-off-85c854a9.json`
- `services/api/test/several-family-off-parity.integration.spec.ts`
- `database/migrations/170_family_jobs_chat.down.sql`
- `database/migrations/170_family_jobs_chat.sql`
- `services/api/src/common/family/family-job.ts`
- `services/api/src/database/repositories/connected-content.ts`
- `services/api/src/modules/chat/chat-family.ts`
- `services/api/test/migration-170.integration.spec.ts`
- `services/api/test/several-family-jobs-chat.integration.spec.ts`
- `services/api/test/several-family-jobs-chat.spec.ts`
