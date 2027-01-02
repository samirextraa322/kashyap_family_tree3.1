# REVIEW-107 — admin portal, version 86

Read-only source review of HEAD `894edccf5` (the code supplied for version 86) on `agent/REVIEW-107`. Severity: **1** urgent security/data integrity; **2** significant wrong behaviour or blocked work; **3** limited impact. No code changes, commits, browser, database, internet, Jest or Playwright. Findings are added as proved; source inspection cannot establish rendered or live-server behaviour.

## Pages and purpose

| Pages | Purpose |
| --- | --- |
| `/` | Dashboard and work waiting for an answer. |
| `/people`, `/people/[id]`, `/tree` | Find, inspect and maintain family records and relationships. |
| `/members`, `/not-joined`, `/missing-details` | Manage accounts, invite relatives and complete records. |
| `/claims`, `/claims/family-code/[id]` | Review requests to join a record or family. |
| `/change-requests`, `/duplicates`, `/marriages`, `/gotra`, `/removal-requests` | Review proposed record changes, possible duplicates, marriages, gotra and removals. |
| `/branches` | Manage legacy branches. |
| `/family-branches`, `/family-branches/[id]`, `/family-branches/new`, `/family-branches/join` | View, manage, split and join family branches. |
| `/family-branches/admins`, `/family-branches/history`, `/family-settings` | Branch administrators, move history and family settings. |
| `/imports`, `/lookup`, `/invitations` | Import records, identify IDs and manage invitations. |
| `/community`, `/chat`, `/reports`, `/broadcasts` | Posts, messages, event reports and notices. |
| `/calendar`, `/map`, `/follows` | Events/reminders, household locations and following. |
| `/cultural`, `/cultural/[id]`, `/cultural/rule-proposals` | Culture stories and proposed rules. |
| `/audit`, `/media-operations`, `/policies`, `/notifications` | Audit history, media work, policy acknowledgement and personal alerts. |
| `/profile`, `/devices`, `/settings`, `/mfa` | Own profile, signed-in devices, application settings and sign-in security. |
| `/how-it-is-going` | Progress and next steps. |
| `/login`, `/privacy`, `/rules`, `/delete-account` | Sign in and public account/privacy information. |

## Proved findings

Finding IDs retain the order in which they were recorded. Presented below in the requested review order.

### Actions and server agreement

### F3 — A saved branch change is reported as a failed request (severity 2)

- **File/line:** `apps/admin/src/app/branches/page.tsx:227–277`; `services/api/src/modules/branch-administration/branch-administration.service.ts:68–97,107–129`.
- **Steps:** Main administrator Mina changes the fictional East branch's English name to “East relatives” and saves. The PATCH succeeds; the subsequent generations or history GET fails.
- **Actual:** The catch for the whole sequence clears the form and selection and reports “Request failed” (or the GET's refusal). The branch transaction has already committed. Even a successful recovery catalogue read does not explain that the save succeeded. A refused write also discards Mina's entered form.
- **Expected:** A confirmed write stays confirmed; a refresh failure is reported separately and editable text survives a refused write.
- **Smallest repair:** Apply the returned saved record immediately, then handle catalogue/history refresh in a separate error boundary. Keep the draft on a definite write refusal.
- **Proof:** Read full save and recovery handlers, page through its ending, API client wrapper and all branch controller/service write paths. GETs are separate transactions and cannot roll back the successful PATCH/POST.

### F4 — A stale recipient preview authorizes a different audience (severity 2)

- **File/line:** `apps/admin/src/app/broadcasts/page.tsx:140–150,338–397,503–540`; server `notification-broadcasts.service.ts:88–98,122–157`.
- **Steps:** Mina selects fictional East branch and presses Preview recipients. While that request waits, change Branch to West. Let the East preview return, then press Send notice.
- **Actual:** Audience controls remain enabled during preview. Changing them clears preview, but the old response unconditionally restores its count. Send now uses West, despite the displayed count belonging to East. The server recalculates current eligibility for West; it has no preview binding and cannot detect this client mistake.
- **Expected:** Displayed preview belongs to the exact audience submitted; an audience change requires another preview.
- **Smallest repair:** Capture an audience key and accept the response only if it still matches (and/or freeze audience controls during the request). Bind Send to that key too.
- **Proof:** Full notice page, controller and service read, including parse/authorization, preview and transactional send. This is incorrect informed selection, not proof of bypassing server authority.

### F5 — Typing during notice send can be silently erased (severity 2)

- **File/line:** `apps/admin/src/app/broadcasts/page.tsx:153–183,477–500`; server `notification-broadcasts.service.ts:122–157`.
- **Steps:** Mina sends “Picnic arrangements” / “Meet at the hall.” While the send waits, append “Bring water.” to Notice. Let the original send succeed.
- **Actual:** Title and Notice stay editable while busy. The request contains the earlier captured text; success unconditionally empties both fields and closes the panel. The newly typed sentence was neither sent nor retained. Audience fields can likewise change during send, while success describes the earlier request.
- **Expected:** Either freeze the submitted form until its result is known, or retain edits made after submission and clearly distinguish them from the sent notice.
- **Smallest repair:** Disable all compose inputs and audience selectors while sending. Keep preview loading separate if allowing edits during preview.
- **Proof:** Full page and server send read. Server persists exactly the parsed submitted title/body; it cannot recover later browser edits.

### F8 — A failed Profile read leaves invented defaults writable (severity 2)

- **File/line:** `apps/admin/src/app/profile/page.tsx:41–59,67–90,119–153,156–166,343–423`; server `profile.controller.ts:54–60,122–130` and `profile.service.ts:464–609`.
- **Steps:** Adult admin Mina has all three privacy settings set to Private. Open Profile while GET `/profile/me` returns 503. When the error appears, press Save privacy without changing anything.
- **Actual:** The initial defaults (Verified community / Immediate family / Private) are rendered after the failed load. Save is disabled only while saving, so PUT succeeds and broadens Mina's stored profile/contact visibility even though her real settings were never loaded. Save profile can similarly submit empty defaults; Save preferences can overwrite stored choices.
- **Expected:** A failed initial read leaves only retry available; no settings can be saved until the account's current settings are loaded.
- **Smallest repair:** Gate editors and all save handlers on a successfully loaded profile for the current account/scope. Preserve that distinction from an empty but successfully loaded profile.
- **Proof:** Complete profile page and API wrappers read; GET/PUT controller mapping and complete privacy transaction read. Server accepts those adult scope values and persists them; this is not a false-success assumption.

### F9 — Automatic sign-in renewal overwrites Profile edits (severity 2)

- **File/line:** `apps/admin/src/app/profile/page.tsx:61–90`; `apps/admin/src/context/auth-context.tsx:77,149–164,337–355,459–466`.
- **Steps:** Mina opens Profile, types “Teacher” into Occupation without saving, then leaves the tab long enough for sign-in renewal. Return to the tab and let the refreshed Profile read finish.
- **Actual:** A new access token reruns the load effect. The page replaces all personal fields, privacy choices and preferences with server values, without checking whether Mina edited them or asking her. The loading branch also removes the editor while fetching.
- **Expected:** Renew authentication without replacing an unsaved form for the same account and family.
- **Smallest repair:** Separate identity/scope changes from token renewal. Load on identity/scope change; renew only the token used by requests. An explicit refresh should protect dirty fields.
- **Proof:** Complete profile page and the renewal/adopt/visibility-listener paths read. No runtime timer test run.

### Finding work and reaching older records

### F1 — Person follows cannot be identified (severity 2)

- **File/line:** `apps/admin/src/app/follows/page.tsx:181–191`; `services/api/src/modules/notifications/notification-follows.service.ts:77–93`.
- **Steps:** Mina follows fictional Arun and Bina using Search people. Reopen Following and try to unfollow only Bina.
- **Actual:** Both rows say “Person · Selected record”. The list response contains person IDs but no names, and the renderer never resolves them or links to the person. Search results do not supply the active-list label. Mina cannot identify the correct Unfollow button.
- **Expected:** Each follow names its target, with a way to inspect it.
- **Smallest repair:** Return a visibility-checked display name with each person follow and render it beside Unfollow. Do not fetch hidden names outside the existing visibility check.
- **Proof:** Read the complete page, controller and follow service through create/list/remove and recipient filtering. No runtime execution.

### F2 — Older active follows have no management path (severity 2)

- **File/line:** `services/api/src/modules/notifications/notification-follows.service.ts:77–93` (`LIMIT 200`); `apps/admin/src/app/follows/page.tsx:38–45,164–214`.
- **Steps:** Mina follows 201 distinct visible fictional relatives. Reopen Following and try to stop updates from the first relative.
- **Actual:** Create has no matching 200-follow limit. List selects only the newest 200 before visibility filtering and returns a bare array; the page has no cursor or load-more action. The first follow remains stored but is unavailable to Unfollow. Recipient resolution also calls this truncated list, so that old follow no longer qualifies for delivery.
- **Expected:** Every saved active follow can be inspected/removed and remains effective until explicitly ended or access is lost.
- **Smallest repair:** Paginate management reads and perform recipient eligibility by the specific follow rather than membership in a capped list.
- **Proof:** Complete page and server create/list/remove/recipient path read; no user-interface workaround identifies an omitted follow ID.


### F7 — Notices older than the newest 50 disappear from the portal (severity 2)

- **File/line:** `services/api/src/modules/notifications/notification-broadcasts.service.ts:172–178`; `apps/admin/src/app/broadcasts/page.tsx:83–95,257–324`.
- **Steps:** Mina can read 51 fictional notices, including an early “Hall arrangements” notice. Open Notices and try to read that early notice again.
- **Actual:** GET returns only 50, with no cursor or total. The page calls them “Sent and received (50)”, provides no older/search action, and can open detail only from those rows. The earlier notice remains readable by its server detail route but has no reachable portal entry.
- **Expected:** Older notices remain discoverable, and a partial list is labelled as partial.
- **Smallest repair:** Add cursor pagination to the list route and a Load older notices button; preserve the selected detail while appending.
- **Proof:** Full notice page/controller/service read; detail permission checks do not provide discovery of omitted IDs.

### Private browser data

### F6 — Unsaved story text and its source's name survive sign-out (severity 2)

- **File/line:** `apps/admin/src/app/cultural/[id]/page.tsx:70–90,112,126–155,429–430`; `apps/admin/src/context/auth-context.tsx:133–139,605–633`.
- **Steps:** In one tab, Mina opens a new culture story, enters fictional “Bina Example” in Told by and a private interview note in Source, then signs out without saving. Keep that tab open at the login page.
- **Actual:** Every edit serializes the whole form, including source, teller name and story body, to sessionStorage. Sign-out clears account keys and the chat outbox but never those draft keys. Navigating to login does not end the tab's sessionStorage. Key partitioning prevents automatic restoration into a different account; it does not erase the private text from browser storage.
- **Expected:** Signing out removes private local drafts, or explicitly offers a deliberate private-draft retention choice before logout.
- **Smallest repair:** Purge this portal's culture-draft keys on all account-ending paths, including other-tab expiry handling. Do not clear unrelated applications' storage.
- **Proof:** Read the story editor through its ending and traced explicit logout, refresh rejection, other-tab account-ending handlers, clearFamilyState and chat purge. Editor clears a draft after save, invalid version or explicit discard; it has no logout cleanup or expiry.

### Accessibility

### F10 — Field instructions are not associated with the input (severity 3)

- **File/line:** `apps/admin/src/components/ui/Field.tsx:24–40,50–70`; concrete caller `apps/admin/src/app/lookup/page.tsx:197–217`.
- **Steps:** Mina uses a screen reader and tabs to Record ID in ID lookup, intending to inspect fictional Bina's record.
- **Actual:** The label is correctly associated, but the instructions (“Paste the full 36-character ID… Only records within your authority…”) have no ID and the input has no aria-describedby. Focusing the input exposes its name without that help text as its accessible description. Field errors have a live alert, but likewise have no field association or aria-invalid state from this shared component.
- **Expected:** Field instructions and errors are available as the focused control's accessible description; invalid controls are identified as invalid.
- **Smallest repair:** Give hint/error stable IDs and connect the actual child input with aria-describedby and aria-invalid, preserving any caller-provided description. Verify with an accessibility-tree test in the repair job.
- **Proof:** Complete Field component and lookup page read. This proves the missing semantic relationship; no claim is made that reading the surrounding text with a screen reader is impossible.

## Separate suspicions and coverage limits

- **Unproved:** Notice text/audience edits clear the request ID even while a send is unanswered. A lost success followed by edits may let an admin create another notice with a new key. The server has correct same-key replay handling; I have not counted this as a duplicate-send proof because editing may intentionally mean a new notice. A repair should offer reconciliation of an unanswered send before editing/resending.
- **Unproved:** Some older page loaders lack account-generation checks. The family boundary's document navigation, keyed remounts and apiFetch epoch checks cover many transitions. I have not proved another-account disclosure or unauthorized branch-admin access and have not reported one.
- **Phone/accessibility:** Inspected shared controls, tables, drawer and selected page markup. The shared table wrapper scrolls horizontally; this alone does not prove unusable 360 px rendering. No new geometry, clipping or measured target-size finding is claimed without rendering. F10 is a source-proved semantic omission.
- **Words/dates:** Looked at portal labels, form text and date formatting call sites. Previously recorded jargon, duplicate branch names, audit panels and small person links are omitted, as are PORTAL-81's invitation-filter race and notification questions. No additional paired-date defect was proved. The page inventory describes routes, not an assertion that every protected page was exercised.
- **Depth:** Detailed end-to-end source tracing concentrated on Following, Notices, Profile, legacy branch writes and story draft retention, with their server handlers. Shared session/family isolation and navigation were inspected. Other pages were inventoried and sampled; this is not an exhaustive sign-off of all actions in the portal. Initial baseline reading: README and PORTAL-59/63/80/81, REVIEW-105 and FIX-106; targeted searches across redesign documents excluded matching known findings.

## Ten to do first, in two jobs of similar size

Both jobs need regression tests against the old behaviour in the repair branch. These are proposed repair jobs, not changes made by this reviewer. Each combines one substantial state/contract repair with smaller related work; actual effort remains an estimate.

**Job A — Safe notices and Profile editing (five findings)**

1. **F8:** Disable Profile writes until the current profile loads; prove a failed GET cannot broaden Private settings.
2. **F4:** Bind recipient preview to the exact audience; test changing branches while preview waits.
3. **F5:** Protect compose inputs during send; test typing after submission starts.
4. **F9:** Keep unsaved Profile edits through token renewal; test a refresh while dirty.
5. **F7:** Add notice pagination and a reachable older-notices action; test 51 notices.

**Job B — Manageable follows, honest saves and local privacy (five findings)**

1. **F6:** Remove private culture drafts on all sign-out/expiry paths; test persistence across same-tab login navigation.
2. **F2:** Paginate follow management and stop using a capped management read for delivery eligibility; test 201 follows and removal/delivery of the oldest.
3. **F1:** Supply visible person names for follow rows; test two distinguishable Unfollow targets.
4. **F3:** Separate branch write results from refresh failures and retain refused drafts; test successful PATCH followed by failed GET.
5. **F10:** Connect field help/errors to controls and expose invalid state; verify the lookup field's accessible description.

## Hand-off

Story **REVIEW-107**; branch **agent/REVIEW-107**; reviewed HEAD **894edccf5**. Changed file: only `docs/redesign/REVIEW-107.md`. No code changes, commit, push, merge, feature-switch change, migration or shared configuration edits. No tests added or run; no typecheck/build, Jest, Playwright, browser, database, internet or test-queue wait. Therefore no failing-before test evidence or runtime validation is claimed; the repair jobs must supply it. The pre-existing untracked Windows-named package-store directory was left untouched.
