# PHONE-104: quick on a cheap phone with a slow line

Measured with `apps/mobile/test/support/slow_server.dart`: a made-up family server, 300 ms an answer, at most six at a time, on the test's pretend clock. These are not phone timings: no device, real network, CPU time or picture decoding was measured. Base `747d9663a`.

## Walks (ms after the tap; "useful" is when the page first has its content)

| Walk | Requests before → after | Useful before → after | Last piece before → after |
| --- | --- | --- | --- |
| Cold start, signed in, to Home | 22 (one sent twice) → 19 | 900 → 900 | 1800 → 1500 |
| Home → Events | 2 → 2 | next frames (saved copy) → same; in memory on a second visit | 350 → 350 |
| Events → Home | 11 → 11 | saved copy, top of page → first frame, same place | 650 → 650 |
| Home → Tree | 6 → 6 | not timed | 650 → 650 |
| Tree → a person | 1 → 1 | not timed | 600 → 600 |
| Person → back to Tree | 0 → 0 | first frame | 0 → 0 |
| Home → Community | 2 → 2 | 350 → 350 first visit, first frame after | 350 → 350 |
| Community → a post | 1 → 1 | not timed | 350 → 350 |
| Post → back | 1 → 1 | first frame | 300 → 300 |
| Home → Chats | 2 → 2 | saved copy or 300 → same | 350 → 350 |
| Chats → a chat → back | 0, then 2 → same | first frame | 300 → 300 |
| Chats → back to Home | 4 → 4 | first frame | 400 → 400 |
| Back to the app after 2 minutes | 6 → 8 | page stays | 350 → 600 |
| Back to the app after 1 hour | 6 → 8 (see note) | page stays | 350 → 600 |

"Useful before" for returns is what the code did (it drew the saved copy or waited), not a timing taken by the walk. The two extra requests on coming back are the link requests and additions waiting for a yes, which the base did not ask again after a short absence. Note: the "5 minutes away" rule reads the phone's real clock, so the walk's one hour did not trigger it; on a phone it also re-reads the news.

### Before: what was wasteful

- Sent twice: `/community/audience` on cold start.
- Not used on the page: `/genealogy/search?page=1&limit=20` and `POST /genealogy/relations` on cold start (signed-in Home shows no name list).
- Waiting without need: on every return to Home the person, tree, news, culture and family list waited for `/profile/me`.
- Left waiting on purpose: the security check before everything, and the profile before any family data (an unlinked account must not ask for it). The chat and notice counts are still asked when Home's frame is built.

## Repairs

Requests and what is seen:

1. Identical questions asked within half a second, while the first is still out, share one answer (`services/genealogy_api_service.dart`). A change, a read chat, another account or family ends the sharing.
2. No name list or relations on a member's Home (an account still looking for its family is as before); asked when the search or the chooser opens (`screens/person_search_screen.dart`).
3. One search travels at a time; only the newest words are sent next.
4. The first screen's questions are asked before what is below (`services/home_preloader.dart`).
5. Home, Events and News open again as they were left, in place, and refresh quietly (`services/page_memory.dart`). Memory only, ten minutes, never chat words. It is dropped on sign out, account or family change, cleared family data, a refusal (403, or 404 for a person, event or post), and any change sent to the server.
6. A remembered Home asks for the profile and everything else together.
7. Coming back to the app asks again for what waits for a yes, and an admin's "to review".

Drawing:

1. A new unread number redraws its button, not the page.
2. Typing a message redraws the send button, not the messages.
3. The open chat list, looked at every 8 seconds, is redrawn only when something is new.
4. Photos given whole to a round avatar are decoded at the circle's size (`widgets/heritage.dart`).
5. The 56-point picture of an unsent post is decoded small.

Lists: the long pages build their rows lazily (`ListView` or slivers); none was changed.

The opening animation was not touched. No package, server change, push text or `review_queue.dart` change.

## Repairs before release

1. **Nothing old stands as current.** When a remembered page cannot be refreshed, Home's one "Showing what was saved at …" line (the same line and place as before) now also covers relatives' requests, additions waiting for a yes, invitation replies, remembrance days and the admin's "to review". It stays across tab changes and goes with the next good answer. A lost review count keeps its number and is never shown as none; "Could not check requests" is shown only when there is no earlier answer to stand by. Events and News already said this for their own lists.
2. **A push or a chat message ends sharing.** A push while the app is open, a tapped push and a chat frame each stop older questions from answering new ones (`newsArrived`). A push also drops what pages remember. Every screen a push leads to asks after that point: chat list, one chat, unread numbers, notices, calendar and reviews.
3. **Unlinked or moved while remembered.** A refused profile, or one naming another person, wipes everything on Home that belonged to the account's old place, drops answers still on their way, and asks anew. A refused profile also clears the saved copy on the phone, as a move already did.

## Not done

- The Tree tab does not keep its place when left for another tab.
- Several-family Home and Events keep their old behaviour.
- Home still asks for all eleven things on each return.
- Nothing was run on a phone.

## Would need the server

- One "Home" answer for single-family accounts, as several-family accounts have, would replace about 15 requests.
- Unread counts for chat and notices in one small answer, instead of the whole chat list.
- `ETag` or "changed since" answers, so a return to a page costs almost nothing when nothing is new.
