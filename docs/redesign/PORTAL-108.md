# PORTAL-108 — safe notices and Profile editing (Job A of REVIEW-107)

No migration, package or feature switch. Browser tests: `e2e/portal108.spec.ts`.

- **F8** Profile shows nothing to edit until this account's settings have been read; after a failed read, one sentence and "Try again". The same for the household record on the map page.
- **F9** An ordinary renewal already kept the token. A renewal after an outage did not, and reloaded pages over what was typed. It now keeps it too. Profile, application settings, policies and the household record load by account, not by token. The sign-in code page no longer clears its setup key or recovery codes during an outage. Chat restarts its live connection when the outage ends.
  - Pages that failed to load during an outage no longer reload by themselves; they keep their "Try again".
  - A change of the account's roles or linked record still reloads the review pages, on purpose.
- **F4** A recipient count belongs to the receivers it was counted for.
- **F5** Text and receivers are locked while a notice is sent; they stay after a refusal or a lost connection. A send with no answer keeps its request number while unchanged. If changed, the page says the first one may have gone out and asks before sending. This memory is lost if the page is reloaded.
- **F7** `GET /notifications/broadcasts?before=<notice id>` gives the 50 before a notice the caller can read (404 otherwise). Without `before` the answer is unchanged, so the phone app is not affected. Portal: "Load older notices".

Phone app (looked at, not changed): profile and notification settings allow saving only after a successful read.
