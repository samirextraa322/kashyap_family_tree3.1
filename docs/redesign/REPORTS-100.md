# REPORTS-100 — Events, photos and chat messages decided on the phone

Branch `agent/REPORTS-100`, from `a4d4f59b`. No migration, no new right, no new
phone notice, no push text changed. Not pushed.

## What a decision does (read in the server)

| Case | Keep | Take away |
|---|---|---|
| Event | `DISMISSED`: closes the report only. Nobody is told. | The resolve route **cannot** take an event away. The app cancels it by the event's own route (`POST /calendar/events/:id/cancel`), then closes the report as `ACTIONED`. Offered only where the event's page says `canManage`. A cancelled event cannot be brought back; it stays, marked cancelled; the usual cancellation notice goes to those on its list (the number is the page's `noticeCount`). No cancellation reason is sent, so the admin's note is not shown to them. |
| Event, may not cancel | same | "Close the report" (`ACTIONED`): the event stays, nobody is told. |
| Photo | `DISMISSED` | `ACTIONED`: `removed_at` is set; nothing in the app brings it back. |
| Chat message | `DISMISSED` | `REMOVED`: `deleted_at` is set for everybody (a kept elder answer is hidden too). |

## Server

- `GET /calendar/content-reports?id=<report>`: the reports of the same event or
  photo, under the list's walls; without the reader's own report and without a
  host hidden from them; adds `ownContent`. Without `id`: unchanged.
- `GET /chat/reports?id=<report>`: the reports of the same message, under the
  list's walls, without the reader's own report; adds `messageId`,
  `ownMessage`, `chatType`, the sender's name (the usual member-name rule) and
  the attachment's type, file name and length. No surrounding talk, no account
  id. Without `id`: unchanged.
- No new route, so `privacy-routes.json` is unchanged.
- `GET /me/open-reports?phone=1`: events, photos and chat messages are listed by
  the rules of the resolve routes. Without it (apps up to version 82): unchanged,
  only for those the admin website lets in.

## App

- Every reported thing is a row that opens. The website card remains only for a
  kind this version does not know.
- `screens/reported_thing_screen.dart`: what was reported, who can see it, why,
  the reporter kept private, the answers, each through the post's decision
  editor with one sentence. Several reports of one thing are answered together.
- Event date and place are shown only if this person may open the event.
- "Keep" waits until a photo or picture was drawn, a voice message played, or a
  file saved. Removing needs no look.
- Own event or message: another admin decides. Own photo or event's photo: only
  removal. Already decided, gone, or decided meanwhile: said so.
- Older server (ignores `id`): the case is picked out of the whole list; the
  sender and kind of chat are not shown.

## Checks

- Database (Postgres): `open-reports` 30 passed; with `chat-reports`,
  `reported-attachment`, `security-31-calendar`, `family-admins`, `play-ready`,
  `report-quota`: 7 suites, 60 passed. With the server source of `a4d4f59b`,
  4 of the new checks fail.
- API: both `tsc` configs and the report, chat service and architecture unit
  tests pass.
- App: analyze clean; `reports_100`, `reports_94`, `reports_98_tour`,
  `theme_guard` pass, and before the last small fixes also `help_screen`,
  `home_46`, `everyday_93`, `next_55_join`, `family_code_join`, `dates_79`,
  `life_77`, `parents_92`, `refuse_73` and the `community*` tests. With the old
  `open_reports.dart` and `review_queue.dart`, 3 `reports_94` checks fail.
- Pictures: `reports_100_tour_test.dart`, `~/.cache/kft-jest-cache/reports100`
  (Nepali light and English dark, 412×915 and 320×640 with 2.0 text).
- Not checked: a real phone, TalkBack, a real voice player or file saver, a real
  server, the event's own page opened from the report.

## Limits

- An older server's list stops at 100 reports.
- A file that came with a message on an older server cannot be opened here.
- A family admin who may not open a private event can still keep or close its
  report, as on the website, seeing only its title and the reasons.
