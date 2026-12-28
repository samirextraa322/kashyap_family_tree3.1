# R5 SQL call-site inventory

Direct uses; transitive wrappers are checked by test/architecture/family-sql.spec.ts. Enabled calls without a family fail closed, including jobs and sockets. This is not completion of the later job/socket migrations.

- `services/api/src/common/family/request-place.ts`: 26, 35, 36
- `services/api/src/common/names/member-names.ts`: 34, 47
- `services/api/src/database/repositories/branch-wall.ts`: 55, 56, 99, 100, 108, 118, 145, 148, 192
- `services/api/src/database/repositories/families.ts`: 33, 34, 63, 72, 73, 78, 140, 144, 158, 159, 180
- `services/api/src/database/repositories/family-door.ts`: 89, 113
- `services/api/src/modules/auth/family-wall.ts`: 88, 94
- `services/api/src/modules/calendar/calendar-eligibility.ts`: 16
- `services/api/src/modules/calendar/event-photos.service.ts`: 272
- `services/api/src/modules/change-requests/change-review-queue.service.ts`: 92
- `services/api/src/modules/change-requests/waiting-additions.service.ts`: 200
- `services/api/src/modules/chat/chat.service.ts`: 114, 226, 569, 643, 706, 728, 828, 987
- `services/api/src/modules/community/community.service.ts`: 250, 362, 376, 414, 536, 559, 579, 594
- `services/api/src/modules/genealogy/person-photo.service.ts`: 44, 49, 50, 147, 199
- `services/api/src/modules/genealogy/privacy/family-circles.service.ts`: 23, 28
- `services/api/src/modules/notifications/asking-notices.ts`: 139
- `services/api/src/modules/notifications/notification-inbox.service.ts`: 404, 414
