# R13 server Home and Events contract

Working implementation on `agent/SEVERAL`, dormant. No rollout, mobile changes, migration, commit or deployment.

## Requests

Both routes require the existing `Authorization: Bearer …` account session. They are account reads: without a selector they enumerate only the caller's live, claimed, unarchived places in active families. Waiting joins, ended places and unavailable accounts grant no access. Family directory data is private to this caller.

`FAMILY_SEVERAL_ENABLED=true` is required. Off or missing returns the same 404 envelope/message as an unknown route, before authentication. No capability or other switch is enabled by this work. Existing routes retain their contracts.

```
GET /me/home?limit=20
GET /me/home?limit=20&datesCursor=…&newsCursor=…&requestsCursor=…
GET /me/events?fromMonth=2027-01&toMonth=2027-02&limit=20
GET /me/events?fromMonth=2027-01&toMonth=2027-02&limit=20&cursor=…
```

`limit` defaults to 20, accepts 1–50, and applies independently to each Home list. `fromMonth` is required for Events; `toMonth` defaults to it. These are **AD** months, `YYYY-MM`, inclusive, from 2000 through 2099, at most twelve months. Month boundaries use Asia/Kathmandu, with an exclusive end at the next month's midnight. Unknown query fields, malformed UUIDs, invalid ranges and invalid/stale cursors return 400.

For one family, send the existing `x-family-id: <family UUID>` header on either route. An unavailable selector returns 403 `FAMILY_CONTEXT_INVALID` with neutral text. It never falls back to another family. Existing single-family endpoints remain available with this header.

## Home response

Types are exported from `@kashyap/contracts` (`several-feed.ts`). All field names below are wire names.

```json
{
  "families": [{
    "id": "11111111-1111-4111-8111-111111111111",
    "nameEnglish": "Fictional Family", "nameNepali": null,
    "pictureUrl": null, "letter": "F",
    "personId": "22222222-2222-4222-8222-222222222222",
    "ownName": "Fictional Member",
    "rights": {"membershipRole": "MEMBER", "roles": ["VERIFIED_MEMBER"], "branchIds": []}
  }],
  "comingDates": {"status": "available", "items": [], "nextCursor": null},
  "news": {"status": "available", "items": [], "nextCursor": null},
  "openRequests": {"status": "available", "items": [], "nextCursor": null},
  "unread": {
    "status": "available",
    "families": [{"familyId": "11111111-1111-4111-8111-111111111111", "notifications": 0, "chat": 0}],
    "notifications": 0, "chat": 0
  },
  "unavailable": []
}
```

The directory includes every eligible family, ordered by UUID; it is never silently truncated. `ownName` comes from that family's Person, not the account's pinned Person. `pictureUrl` is currently null because the family schema has no family-picture field; use `letter` from the stored family name. Do not substitute the app logo. `membershipRole` is `OWNER`, `ADMIN` or `MEMBER`; roles and branch IDs are local to this place. Rights in this response are display hints; writes still resolve current rights in their selected family.

Each item has:

| Field | Format |
| --- | --- |
| `id` | Immutable source UUID, together with `kind` and `familyId` |
| `familyId` | Original source family UUID; preserve it when opening a detail/action |
| `familyName` | Stored English name, otherwise stored Nepali name |
| `kind` | `EVENT`, `BIRTHDAY`, `REMEMBRANCE`, `POST`, `LINK_REQUEST`, `RELATIVE_INVITATION` |
| `date` | Event/request/post UTC instant; birthday/remembrance civil AD `YYYY-MM-DD`; nullable |
| `title` | Stored event/post title or permitted birthday/remembrance Person name; null for request summaries |
| `location` | Optional stored event/remembrance location, nullable |
| `dateBs` | Optional original BS value, nullable; never an invented conversion |
| `lifecycleState` | Events: stored lifecycle, including cancelled Events in the month view |
| `content` | Posts: stored text |
| `authorName`, `authorNameNepali`, `authorNameEnglish` | Posts: existing member-name and privacy projection; nullable |

Home dates cover today through thirty days ahead in Nepal. Only explicit event instants, existing eligible exact-AD birthdays and stored remembrance days enter this ordered list. Birthday and remembrance sources retain their independent existing switches. An unconvertible BS/Tithi-only event is not assigned an AD instant or placed into an AD month. No illustration date or ritual rule is used.

Coming dates sort ascending by `(UTC sort instant, kind, familyId, id)`. Civil dates sort at Nepal midnight without presenting that as an organizer's supplied time. News and requests sort descending by the corresponding key. Microseconds are retained in cursors. Two independent events at the same time stay separate.

Each list owns its own opaque cursor. Pass it back in that list's named query parameter; other lists may be ignored by the client during a continuation. Cursors bind account, list, selected-family filter, date window, membership/policy versions and visibility-setting versions. Do not decode, modify, share across tabs/families/accounts, or reuse after a filter change. On 400, refresh that list from its first page. No aggregate response or cursor is cached by the server; responses use `Cache-Control: private, no-store`.

Unread values count currently eligible unread family inbox entries, with `chat` the CHAT subset; do not add chat again to notifications. Account-only direct conversations have no source family and are outside these family counters. Reply-count notices reuse current answer, circle and branch checks. Counts are not fake zeros on an outage.

## Events response

```json
{"families": [], "events": {"status": "available", "items": [], "nextCursor": null}, "unavailable": []}
```

`families` and items have the same schema as Home. Use `events.nextCursor` as `cursor` with unchanged month filters and family header. The month feed includes event, birthday and remembrance sources, ordered ascending by the same key. Detail/action requests must carry the item's family context.

## Failure handling

A list failure produces `{"status":"unavailable","items":[],"nextCursor":null}` and its name in `unavailable`. Keep successful sections on screen and show an unavailable state for the failed section, rather than “nothing here”. A failed unread section is `{"status":"unavailable","families":[],"notifications":null,"chat":null}`. Requests and unread share one statement and are both unavailable if that statement fails. If the directory read fails, all dependent sections are unavailable. Explicitly bounded birthday/reply candidate overflow is unavailable, never a silently truncated count.

## Query budget and shared rules

Nonempty Home uses four sequential data statements, independent of family count: live places plus canonical bounded circle walks and birthday candidates; merged dates; merged news; requests plus unread. Events uses two. Authentication/session/MFA checks are the unchanged shared middleware and are outside this **data-handler** statement count. The tests count every `DatabaseService.query` made by the handler and assert serial execution for 1, 2, 3, 10 and 50 fictional memberships; real PostgreSQL covers one, two and three places. This is not a claim of four total SQL statements including authentication.

Calendar visibility, recurrence, private-branch membership, circle classification and subject consent, birthday policy, community list policy, member names, reply notice eligibility and inbox eligibility use their existing implementations/public policy builders. No cross-family context is synthesized, and every content statement rechecks live source membership before sorting/counting/limiting. Existing indexes from 149/169 cover family feed access; no migration 172 is added.

## Known remaining scope

The request summary currently includes participant link requests and the caller's waiting relative invitations. It does **not** yet include the existing `/change-requests/to-confirm` family-addition confirmation list. That list's live independence, duplicate and private-branch review rules require a shared batch-policy refactor before it can fit this statement budget. Do not treat this document as completed R13 acceptance or enable the feature with that source missing. Legacy family-addition reads retain their existing rules and contracts.

No real 50-family latency/EXPLAIN benchmark or mobile rendering validation is claimed. Full launch benchmarking and P4/P7 display decisions remain rollout work.

## Verification record

- Affected integration batch before the memory interruption: 16 files, 202 tests passed, one worker.
- Final R13 file after all feed changes: 13/13 passed under `NODE_OPTIONS=--max-old-space-size=1400`.
- Final focused privacy file: 3/3 passed; runtime inventory 566 routes, no unregistered entries.
- Unit/architecture verification: 17 files, 153 tests passed. Normal and strict API typechecks passed; contracts rebuilt with the installed TypeScript compiler (pnpm build was unavailable locally).
- Prior `app.module.ts` registration restored temporarily for regression proof: R13-T01 failed with expected HTTP 404; current registration restored in `finally` and final R13 tests passed.
- No commits, pushes, deployments, activation, mobile edits or migration edits. The family-addition source gap and authentication exclusion from the four-data-query budget remain as described above.
