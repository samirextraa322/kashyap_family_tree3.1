# SEVERAL R14 — server contract for the app

Branch: `agent/SEVERAL`. No commit, push, installation or deployment. Migration: `173_family_picture_place_version.sql` and its `.down.sql`; migrations through 172 are unchanged. `FAMILY_SEVERAL_ENABLED` remains off by default.

## Personal direct conversations

With the several-family switch on, an authenticated current participant can use an **existing personal DIRECT conversation** without `x-family-id`, even with several active places. This covers conversation details, messages/search, text sending, delivered/read receipts, deletion/mute/block operations, calls, upload intents, signed raw uploads, attachment sends, and attachment downloads/retry. Existing account, participant, age, block, scanner, upload ownership, history and message checks still apply. An existing empty personal conversation remains available after the shared membership ends; neither previous messages nor current shared membership is required. Unplaced/code-join waiting-room conversations are excluded.

Groups and family conversations retain their source-family requirements. `POST /chat/conversations` still requires an unambiguous family in which the intended person is visible. An existing conversation does not authorize a new contact. Supplying a family selector still requires a currently available place; conflicting selectors refuse. Responses contain no other-family membership directory. Names/photos retain their existing selected-place visibility rules and may be absent; absence is not evidence of another membership.

The authentication exception uses the existing context statement, including the upload-intent-to-conversation lookup. No new context statement is added. Personal writes do not borrow family administration or require a family-authority lock; participant/conversation locks and direct safety checks remain.

## Place cache versions

Enabled `GET /families/mine` adds a `placeVersion` **string** to every existing family summary. It also adds `pictureUrl` as described below. Existing keys retain their meanings:

```json
{"families":[{"familyId":"11111111-1111-4111-8111-111111111111","placeVersion":"<opaque 32-character token>","pictureUrl":null}],"canStartFamily":false}
```

This is a field illustration, not a complete family-summary response. The enabled `/capabilities` response retains all its existing fields and adds:

```json
{"places":[{"familyId":"11111111-1111-4111-8111-111111111111","placeVersion":"<opaque 32-character token>"}]}
```

`places` includes only the caller's active memberships in active families, ordered by family UUID. It includes no other account's places. The value for a family matches `/families/mine` at the same database state. An empty directory is `[]`. Do not parse the token as a number or compare it across families. Store it under `(accountId, familyId)`; discard cached rights, branches and visibility-dependent data when it differs. Remove a place's cached data when it disappears. Responses can race with a membership change: refresh the directory after an action refuses. The token is an invalidation hint, never write authority.

The token is a short opaque MD5 change fingerprint computed inside the existing place-loading SELECT. It covers the caller's membership (including status/version), own person and names, applicable local roles, own/assigned branches, family branch privacy and caller administration, visibility settings, waiting requests, family status and picture. It is not a cryptographic authorization mechanism. There are no cache triggers, counter columns, family-row writes or extra statements. Unrelated people/import/sign-in writes do not invalidate every account's place. Feed cursors bind the same fingerprint.
Capabilities ETags include the enabled `places` list, so a relevant change prevents an old 304. Continue sending `If-None-Match`; on 304 keep the previous complete capabilities response. `/families/mine` remains `private, no-store`. With the switch off, `places` and `placeVersion` are absent and no version lookup is made by capabilities; directory versions add no SQL statement in either mode.

## A family's own picture

These routes work with the several-family and family-start switches off as well. The family UUID in the path names the place; with several families enabled, conflicting selectors refuse. Bearer authentication and **current membership of that family** are required for every byte read. A copied URL grants nothing to an outsider, a waiting code-join account, an ended member, or an administrator of a different family.

| Method | Path | Input | Success |
| --- | --- | --- | --- |
| POST | `/families/:familyId/picture` | JSON below | 201, upload result below |
| DELETE | Same path | none | 200, `{"removed":true}` |
| GET | Same path | `assetId=<uuid>&variant=display` | 200, private image bytes |

Only an active membership with role `OWNER` or `ADMIN` in this family can set/remove the picture. This rule also applies to the first family; app-wide administration alone is not a family membership role. Rights are rechecked under locks inside the write transaction after image processing. Deletion/replacement immediately invalidates the old URL. Old bytes use the existing deletion queue unless legally held. Removed/held bytes stay inaccessible through these routes.

Upload body:

```json
{"mimeType":"image/png","dataBase64":"<standard padded base64 bytes>","crop":{"left":0,"top":0,"width":10000,"height":10000}}
```

`crop` is optional and uses the existing profile-photo 0–10000 coordinates. JPEG, PNG and WebP only; maximum original size 10 MiB. The existing profile scanner, exact base64/magic-byte checks, decoded dimensions (8192 per side, 20 million pixels), single-image restriction, crop validation, private storage and thumbnail/display derivatives are reused. No URL or pre-existing media ID can be submitted as a picture. Scanner failure remains fail-closed.

Successful upload has the existing profile-upload fields:

```json
{"assetId":"22222222-2222-4222-8222-222222222222","url":"/families/11111111-1111-4111-8111-111111111111/picture?assetId=22222222-2222-4222-8222-222222222222&variant=display","sha256":"<checksum>","sizeBytes":1234,"mimeType":"image/png","quarantineStatus":"CLEAN","scanEvidence":{}}
```

`scanEvidence` is the existing scanner evidence object, not necessarily empty. Resolve the relative URL against the API base and send the bearer token. This URL has no bearer capability or public storage access. GET supports `original`, `thumbnail`, and `display`; omitted variant means `display`. Display/thumbnail may return 503 while the derivative is processing: show the family letter and retry. Refusals use the existing HTTP error envelope; missing/foreign bytes are not distinguishable. Reads send `Cache-Control: private, no-store`, `X-Content-Type-Options: nosniff` and an attachment content disposition. Do not persist private bytes in a shared/public image cache.

`pictureUrl` is a nullable relative authenticated display URL in `/families/mine` summaries and the `families` arrays of `/me/home` and `/me/events`. Null means use the existing family-name letter, never the app logo. Home/events retain their existing several-family gate. No join-by-code response gains a picture: the existing code pages expose the name but have no family-picture field, so their response and access stay unchanged.

The dedicated source purpose remains on media after removal/replacement, and family pictures are stored in their own isolated bucket/prefix (`private-family-pictures`, local directory `family-pictures/`) rejected by older profile readers. Profile/evidence media routes cannot serve them, even to their uploader or an app administrator. Database guards prevent reusing them as a personal avatar, join-profile avatar or evidence attachment. Actual set/remove changes record `FAMILY_PICTURE_CHANGED` in the existing audit outbox with entity type `FAMILY` and the family UUID; no bytes or personal data enter the audit entry. The down migration refuses while dedicated family picture bytes have not been purged, to prevent a rollback opening them as ordinary profile media. Migration 173 applies metadata-only changes under `lock_timeout = '2s'` and `statement_timeout = '5s'` with `NOT VALID` foreign keys; index creation and constraint validation run separately via `database/backfills/173_family_picture_indexes.sql`.

## Switch-sheet fields

With the several-family switch enabled, each `/families/mine` summary additionally contains:

```json
{"ownName":"Fictional Person","ownNameEnglish":"Fictional Person","ownNameNepali":null,"placeRole":"MEMBER","visiblePeopleCount":null}
```

`ownName` uses the same primary-name projection as `/me/home`; English/Nepali select the primary name in that language, or null. Names come from the caller's person in this family, never the account's person in another family. The shared role-assignment SQL preserves home's family-grant and branch restrictions. `placeRole` is OWNER or ADMIN for those memberships, otherwise BRANCH_ADMIN for a valid local assignment, MEMBER for an ordinary linked membership, WAITING for an active membership without a person. Existing `role`, `peopleCount` and other keys retain their meanings. `visiblePeopleCount` is null: an exact privacy-filtered tree count needs costly audience work; the old tree count must not be treated as that number. No additional statement is issued. With the switch off these new fields and `placeVersion` are absent.

## Privacy matrix and verification

| Caller/state | Directory fields | Picture | Personal direct chat |
| --- | --- | --- | --- |
| Active member | Own active families, own local names/role only | Read own family | Current participant and existing safety rules |
| Local owner/admin | Own local role only | Set/remove own family | Same participant rules |
| Other-family admin/outsider | No foreign directory | Refused | No participant bypass |
| Waiting without active membership / ended | No active place | Refused | Existing personal conversation rules retained |
| Switch off | Existing payload and statement budgets | Existing picture rules | Existing selector rules |

The picture routes remain in `test/support/privacy-routes.json`; reaction routes, storage, hydration and audits have been removed. The app has no chat reaction feature. Direct chat work and dedicated picture purpose guards are retained.

R14, branch `agent/SEVERAL`; no commit. `place-summary.spec.ts` supplies a migration regression that fails against the previous uncommitted migration (it contains all three forbidden cache/reaction objects), plus deterministic family-local SQL controls. `migration-173.integration.spec.ts` now checks their database absence and picture down/up. `several-r14.integration.spec.ts` checks the new field format and caller-local invalidation; existing picture and direct-chat controls remain. Shared callers affected: family summaries (mine/detail/start/code-sharing), aggregate home/events/cursor binding, capabilities ETag and chat hydration (message/search/send).

Current verification results are recorded below; previous-job counts are not evidence for this revision. Database execution is blocked: the local runner cannot access its cache/database within the sandbox, and automatic approval review rejected escalation because it writes outside the requested folder. Neither the R14 database files nor the prior job's database neighbours have been rerun successfully. No live migration, deployment, install, commit or push occurred. The unrelated cache directory is untouched.

Revision checks: contracts rebuilt using the already-installed compiler; normal and strict API typechecks passed; seven architecture files (25 tests) passed; 12 focused files (100 tests) passed, one at a time through the heavy-command gate. Files: place-summary, several-feed, chat.service, chat-event-card, chat-everyday, chat-media, chat-attachments, chat-calls, chat-attachment-uploads, direct-chat-safety, chat-voice-messages, several-family-jobs-chat. Capabilities could not bind a test HTTP socket (EPERM). Migration database file could not connect (EPERM); database privacy and remaining prior-job integration files were not run. `git diff --check` passed. The migration no-object regression would fail on the previous uncommitted migration; no historical server comparison was executed for this revision. Shared files changed include the contracts and common family projection helper; no manifests, lockfiles, app.module.ts or .github changes.
