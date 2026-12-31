# Several Families — Trial Family Journey (`agent/JOURNEY-59`)

End-to-end HTTP-only trial journey before switching `FAMILY_SEVERAL_ENABLED` on.
Integration test: [`services/api/test/several-journey.integration.spec.ts`](../../services/api/test/several-journey.integration.spec.ts).
Executed against real NestJS `AppModule` (with `applyHttpSecurity`, `ValidationPipe`, real `JwtAuthGuard`), real PostgreSQL 16 + Redis 7 via `dbtest.sh`, real OTP sign-in (`/auth/otp/request` -> `/auth/otp/verify`), real `SeveralBackfillService` completion, and real background jobs (`ImageDerivativesService`, `NotificationDispatcherService`, `CalendarDeliveryService`, `BirthdayService`, `AccountDeletionService`, `ProfileService.processMediaDeletionQueue`).

No commit, push, install, or product-code changes made. All people are fictional (Maya, Hari, Sita, Kiran Karki; Anil, Deepak Adhikari).

## Findings

### DEFECT-01 — **P0 / BLOCKER**: Migration 166 database guards block joining or starting a second family

- **Where:** `database/migrations/166_family_places.sql` lines 55–91 (`guard_single_family_place()` on `family_memberships` and `guard_single_family_claim()` on `persons`).
- **Observed:** With `FAMILY_SEVERAL_ENABLED=true`, `FAMILIES_START_ENABLED=true`, `FAMILY_CODE_JOIN_ENABLED=true`, and all several-family backfills complete, Anil approving Maya (who owns Karki) into Adhikari via `POST /family-code-join/admin/requests/:id/decide` fails with:
  ```
  HTTP 500 Internal Server Error
  PG 23514: Several family places are not released
  WHERE: PL/pgSQL function guard_single_family_claim() line 11 at RAISE
  ```
  The same guard blocks any account with an active claim/membership in one family from starting a second family or being approved into a second family.
- **Root cause:** Both triggers check `current_setting('kft.several_family_fixture', true) IS DISTINCT FROM 'on'`. No production code in `services/api/src/` sets this GUC, and no later migration lifts or drops those triggers. Existing integration tests (`two-family-fixture.ts`, `several-family-lifecycle.integration.spec.ts`, etc.) never caught it because they manually inject `SET LOCAL kft.several_family_fixture='on'`.
- **Required fix before launch:** Owner must approve a new numbered migration (plus `.down.sql`) that drops or updates `family_places_release_guard` and `family_claims_release_guard` when several families is ready to release. Do **not** edit applied migration `166_family_places.sql`.
- **Workaround in journey test:** The test first calls `POST /family-code-join/admin/requests/:id/decide` with no GUC and records this blocker. Only if it returns 500 does it retry that single approval with a scoped `db.transaction` spy setting `kft.several_family_fixture='on'` (matching `several-family-lifecycle.integration.spec.ts`), immediately restoring `db.transaction` so Phases 2–6 run completely unpatched.

### DEFECT-02 — **LOW**: Missing `firstName` on `POST /genealogy/people` returns HTTP 500 instead of 400

- **Where:** `services/api/src/modules/genealogy/genealogy.service.ts` (`createPerson`) -> `services/api/src/database/repositories/person.repository.ts:186`.
- **Observed:** Sending `names: [{ language: 'en', fullName: 'Probe Missing First', isPrimary: true }]` without `firstName` throws an unhandled PostgreSQL error:
  ```
  PG 23502: null value in column "first_name" of relation "person_names" violates not-null constraint
  ```
  returning HTTP `500` instead of `400 Bad Request`.
- **Note:** Pre-existing validation gap, not specific to several families. Left unpatched to keep this branch free of unrelated shared-code edits.

### Release Note — **LOW (Intentional Design)**: Unscoped v57/v58 writes refused when an account has 2+ families

- **Where:** `services/api/src/modules/auth/family-context.ts:96-98`.
- **Observed:** Once Maya belongs to both Karki and Adhikari, unscoped `GET` requests without `x-family-id` continue serving her first family (`Karki`), while unscoped `POST /profile/photo` (no `x-family-id`) returns `403 FAMILY_NOT_CHOSEN` (`"Choose an available family."`).
- **Assessment:** Intentional fail-closed safety rule so an older v57/v58 app cannot mutate the wrong family. Document in release notes: a multi-family member on v57/v58 must update the app to edit/post/upload photos while in 2+ families. Single-family accounts are unaffected.

### Minor Observation — **INFO**: Non-immediate family member visibility & recusal

- Maya (joined as Anil's spouse) correctly hit `403 CLAIM_4004` when Anil tried to approve her own name-change request (`EDIT_PERSON`); Deepak (non-immediate relative promoted to admin by Anil) succeeded.
- Maya's follow request on unlinked Deepak returned `404` because he was outside her visibility circle until linked; following her spouse Anil succeeded.

## What Passed (Phases 1–6, 7/7 tests green after scoped GUC bypass for DEFECT-01)

1. **Phase 1 — Start, tree, join, half-approved -> approved:** Real OTP sign-in, `/capabilities` reports `severalFamilies: true`, Maya starts Karki, adds parents + brother, uploads family picture + post + photo + event, Kiran joins Karki. Anil starts Adhikari + Deepak joins. Maya previews Adhikari code (no Karki leak), views names-only tree, submits `ADD_SELF` as `SPOUSE`, stays half-approved (Karki works, Adhikari denied, `/families/mine` shows only Karki), then approved (blocked without GUC by DEFECT-01; succeeds with GUC).
2. **Phase 2 — Aggregation, separate identity, zero leaks:** `/me/home` and `/me/events` show both families; Maya posts + attaches photo in Adhikari and RSVPs Adhikari event; changes her name (`EDIT_PERSON` approved by Deepak after Anil recusal) and uploads distinct photos via `sharp` (`ETag` and WebP bytes differ) and edits occupation in Adhikari — Karki stays unchanged. Cross-family `x-family-id` tampering returns 403/404. Exhaustive canary scan across Kiran (Karki), Anil (Adhikari), and Deepak (Adhikari) on 15 read endpoints each (45 requests) plus search/counts finds **zero** cross-family names, IDs, or counts.
3. **Phase 3 — Feature isolation & rights:** Follows, branch group chats, notices (zero shared IDs, cross-family mark-read refused), birthdays (no foreign person IDs), tree (cross-family refused), search, own data export (`version: 2`, separate `families[]`, no other members' messages/phones), and admin rights (owner in Karki, member in Adhikari, mismatched selector refused).
4. **Phase 4 — Leave, handover, rejoin:** Maya leaves Adhikari — her Adhikari post and media stay for Anil & Deepak (Decision 30); Maya loses access to directory, `/me/home`, `/me/events`, follows, and all 18 dead link/write/media probes (both unscoped and with `x-family-id: adhikariId`). As Karki owner she cannot leave (`409 FAMILY_HAND_OVER_FIRST`); hands over to Kiran, leaves Karki (0 families; Karki post stays), then rejoins Adhikari with a fresh family code (claiming her old unlinked person record).
5. **Phase 5a & 5b — v57/v58 compatibility:** While in both families, unscoped reads stay on Karki and unscoped writes return `403 FAMILY_NOT_CHOSEN` (intentional). After leaving Karki and rejoining Adhikari, unscoped reads (`/profile/me`, `/community/posts`) never expose Karki and `/me/home` shows only Adhikari.
6. **Phase 6 — Account deletion:** `POST /profile/delete-challenge` -> `POST /profile/delete` -> real `AccountDeletionService.runDue(+31d)` -> `processMediaDeletionQueue()`. Maya's token returns `401`; Karki (4 people) and Adhikari (3 people) remain intact with Maya's person records unclaimed.
