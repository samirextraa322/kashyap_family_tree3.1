# R6/R7 hand-off

Branch agent/SEVERAL, base HEAD 31ed8003. No commit or push. Shared child-check repair untouched.

Implemented selected-family community/event queries, local names/relatives/photos, scoped writes and transaction authority locks, content source snapshots, story-picture scope, and migration 169 with guarded rollback. Switch-off parity extended by 11 Community/Event operations; captured against original sources before implementation. The old sources failed both-direction post access and event-search regressions; implementation restored afterwards.

Validation: both API typechecks and all 170 unit/architecture files passed individually (172 successful processes including typechecks). Final expanded T03/T07 integration file passed 15/15. Migration 169, disabled parity, existing several-family reads, and 5,000-person benchmark passed. Neighbor integration queue: 27/28 initially passed; migration-169 fixture lacked a required author, corrected and rerun successfully. Neighbors included Community HTTP/reactions/blocks/filters/auto-publish/Reels, feed search, calendar delivery/guests/proxy/roster/names/history/visibility/audiences/defaults/unlinked organizer/query counts/photos, cultural content/roots, family walls/name privacy, and migration-upgrade/full rollback. Earlier neighbor results precede the final transaction-lock additions; those callers have not all been rerun after that final edit.

Not complete: strict no-slowdown requirement is unmet by the measured sample: 5,000-person Community p50 disabled 32.7 ms, enabled 33.8 ms; p95 45.4/50 ms. Identical normalized content; enabled adds one canonical context statement. No Events performance benchmark or complete connected-family/private-branch/moderation concurrency matrix was established. No separate polls/albums/voice controllers were found in Community/Calendar; no new such product features were invented. R8 background jobs/event chat remain outside this change. Full caller inventory for shared SQL helpers is retained at /tmp/kft-r67-callers.txt; complete caller-suite closure remains unverified. Keep FAMILY_SEVERAL_ENABLED off.

Next step: finish caller-suite closure and missing privacy matrices, then optimize and remeasure the performance gap before approving R6/R7 as complete. No deployment or live database changes.

Files (including shared common/family and database repository surfaces):

- services/api/src/common/family/request-place.ts
- services/api/src/database/repositories/families.ts
- services/api/src/modules/calendar/calendar-audience.service.ts
- services/api/src/modules/calendar/calendar-eligibility.ts
- services/api/src/modules/calendar/calendar-proxy.ts
- services/api/src/modules/calendar/calendar.service.ts
- services/api/src/modules/calendar/content-reports.service.ts
- services/api/src/modules/calendar/event-photos.service.ts
- services/api/src/modules/community/community-audience.ts
- services/api/src/modules/community/community-notice-eligibility.ts
- services/api/src/modules/community/community-reel.service.ts
- services/api/src/modules/community/community.service.ts
- services/api/src/modules/cultural-rules/cultural-content.service.ts
- services/api/src/modules/cultural-rules/cultural-people.ts
- services/api/src/modules/cultural-rules/cultural-pictures.service.ts
- services/api/src/modules/cultural-rules/family-texts.ts
- services/api/src/modules/cultural-rules/our-roots.service.ts
- services/api/test/fixtures/several-off-85c854a9.json
- services/api/test/several-family-off-parity.integration.spec.ts
- database/migrations/169_family_content_sources.sql
- database/migrations/169_family_content_sources.down.sql
- services/api/src/common/family/content-actor.ts
- services/api/test/migration-169.integration.spec.ts
- services/api/test/several-family-content.spec.ts
- services/api/test/several-family-content.integration.spec.ts
- services/api/test/several-family-content-speed.integration.spec.ts
