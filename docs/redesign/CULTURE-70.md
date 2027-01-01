# CULTURE-70 — two quiet minutes

1 January 2027. Sita, 38, then her father-in-law, 74, with large text. Branch `agent/CULTURE-70`; no commit.

Read builder-rules and the seven earlier reviews, including the manager's changes. Their findings are not counted again. Looked at all **98 supplied PNGs** with the image tool, whole and labelled on 17 sheets. Read `test/culture_70_tour_test.dart`; its stops run independently.

Picture stems below include every supplied variant. Failure and waiting cases identified in source have no supplied picture of that state.

| Step | Picture | What goes wrong for this person | How serious |
|---|---|---|---|
| 10 · CULTURE-70-01 | `10-roots-admin-contribution-missing-editor-*` | The writing label overlaps Sita's words. Father cannot read the full source question. | High. Put wrapping labels above both fields; keep the source optional. |
| 10 · CULTURE-70-02 | Same roots editor; lower controls in source | Send does not name the review. The audience line assumes approval and says “only”, excluding reviewers. | High. Say Send for review; say who can read it if approved. |
| 08 · CULTURE-70-03 | `08-culture-filled-*` | Search culture and history is cut off, including at 1.6×. Father loses the question. | High. Move the same label above the field. |
| 08 · CULTURE-70-04 | Culture list; failed search in source | After a failed search, Sita must discover the pull-down gesture or use Search again. The error offers no retry. | Medium. Put Try again inside the error; retain her search. |
| 11–12 · CULTURE-70-05 | `11-notices-*`, `12-book-*`; waits in source | Book loading spins; notice loading has a moving bar. Father already has words telling him to wait. | Medium. Keep still words and the book's page count and Cancel. |
| 12 · CULTURE-70-06 | `12-book-first-page-*`, `12-book-many-people-*` | Father must swipe accurately to change pages. There is no worded alternative. | High. Previous page and Next page use the existing pager; disable at the ends. |
| 12 · CULTURE-70-07 | `12-book-many-people-*` | Names are tiny in the fixed preview. Increasing phone text does not enlarge the printed page. | High. Enlarge page opens that page for pinch and pan; session changes hide it. |
| 11 · CULTURE-70-08 | `11-notices-list-missing-unread-*`; detail failure in source | After a failed open, Try again reloads the list instead of retrying that notice. Sita has to find it and tap again. | High. Retry the exact detail request, with the same session and server permission checks. |

All eight have mobile edits and regression cases. Buttons retain words and existing theme colours. No package, shared signature, server, schema, generated calendar data or feature switch changed. The lunar ritual remains off and was not designed here.

## Other stops

Home gives the next family event, relatives and news; its older navigation and card findings are not repeated. Calendar, past events and the book already pair recorded BS and AD dates. At large text the calendar puts the second date below the grid; this is not a missing conversion. Seven columns are under 48 px wide on this phone; a larger calendar layout remains later mobile work.

Culture can be read from the list, including already loaded words after losing internet. Roots already knows the writer and branch; it does not ask Sita to type them. Who told you is a separate, optional source, not the signed-in author. Its branch/gotra choice uses recorded scope. Gotra changes already use governed correction requests; the tour's missing direct admin editor is not proof of missing server authority.

Official notices have no read state in their list/detail contract. No read badge or acknowledgement was invented. The book's shared picture proves a share request, not delivery. Family areas, deceased person, memorial and My relatives have an available next action in the supplied pictures; fixture names, absent fixture dates and photo placeholders are not findings. The memorial's ordinary family remembrance date is separate from the disabled lunar ritual.

For two minutes, Sita can read news or a memory without writing a new title, author or branch. A published story's list date uses AD; pairing it with BS is later mobile work with the existing conversion table, not a server proposal. No new colour-only status was found in these stops. No claim is made that every existing control meets 48 px.

## Comparison

[Hamro Patro](https://www.hamropatro.com/en/apps/nepali-patro) offers a calendar with festivals, so a reader may expect something to look at on a day without a family event. Here the period endpoint supplies family events, not a general festival layer; do not fill the gap with guessed dates. [WhatsApp](https://faq.whatsapp.com/453914586839706/?cms_platform=android&locale=en_US) lets a person choose a chat and share a document or photos. Sharing this book similarly needs an explicit destination; opening the share sheet does not prove anyone received it. These are task comparisons, not interviews with this family.

## Source and verification

Read mobile Home/calendar/culture/article, roots, notices and book paths; inspected the map, memorial and My relatives through the tour and pictures. Server checks: `cultural-rules/our-roots.service.ts` and controller, cultural content's review and published queries, `notifications/notification-broadcasts.service.ts` list/detail, and calendar period/date handling. Roots writing enters REVIEW; approved branch/gotra texts have scoped reads; reviewers can return writing. Notice detail rechecks eligibility and can return not found.

Changed `cultural_content_screen.dart`, `our_roots_editor.dart`, `official_notices_screen.dart`, `family_book_screen.dart`. Added `test/culture_70_test.dart`: eight groups × two languages × two themes × 1.6/2.0 = **64 authored cases**, at 320×640. These test labels, exact retry, retained search, still waits, pager buttons, zoom gestures and session hiding.

Expected failures before repair: 01 labels remain inside fields; 02 Send and unconditional audience wording; 03 clipped search decoration; 04 no retry; 05 moving indicators; 06 no worded page controls; 07 no enlarged view; 08 detail load count stays one after retry. **These are source expectations, not executed failing-before proof.** The manager must run against the previous production files and the repaired files.

Dart formatter parsing and `git diff --check` passed. No Flutter analyze, tests, old-code execution or after pictures were run, as requested. Manager checks: `culture_70_test.dart`, the supplied tour, roots, cultural content, family-book screen/layout, official-notice/session, Home, language and theme neighbours. Existing wording assertions may need review. No commit SHA: no commit was made.

Not looked at: a real phone, TalkBack playback, a real keyboard, live server/network, native PDF save/share destinations, after pictures, an interview with Sita or her father-in-law, or the rest of the API. No claim that the authored tests pass.

## Later server proposals

- **Festival calendar:** Add an approved, sourced festival-day dataset and a read endpoint with coverage and unavailable states, behind the owner's decision. Mobile can then show those dates alongside family events without enabling lunar rituals or guessing observances.
- **Notice read state:** Add an account-bound read timestamp for authorized official notices and return it with list/detail responses. Keep opening, marking read and any explicit acknowledgement separate, so reading never becomes a promise of agreement or delivery.

Manager, 1 Jan 2027: the word “only” is back in the audience line (“If approved, only members of your branch can read it”): it is the promise people look for before writing. On the laptop `culture_70_test.dart` 64/64, the tour 48/48, 98 pictures drawn again. Not tried on a real phone.
