# Google Play Data safety draft — Nepali Bansawali

> **Draft, to be approved by the owner before submitting to Google Play Console.**
> Every answer below is written from the current repository code (`agent/PLAY-READY`). Re-check all answers if third-party SDKs, analytics settings, or server providers change before launch.

## 1. Overview answers
- **Does your app collect or share any of the required user data types?** Yes (collected for app functionality, security, and optional pilot analytics when enabled).
- **Is all of the user data collected by your app encrypted in transit?** Yes in release builds (`apps/mobile/lib/services/api_endpoint_config.dart` refuses non-HTTPS endpoints in release mode; WebSocket uses `wss://`). Verify TLS certificate checking on the production database and reverse proxy before launch (`render.yaml` notes relaxed test settings).
- **Do you provide a way for users to request that their data is deleted?**
  - **In-app path:** Yes — Profile -> Settings -> Delete my account (6-digit code confirmation, 30-day grace period; signing in within 30 days cancels).
  - **Web link (Play Console "Delete account URL"):** `<HOST>/delete-account` (served by `apps/admin` without sign-in; set `PUBLIC_HELP_EMAIL` before submitting so visitors who cannot open the app have a real contact address).
- **Does your app share data with third parties for advertising or marketing?** No. No ad SDKs are included, and `AndroidManifest.xml` explicitly sets `firebase_analytics_collection_enabled=false` and `firebase_messaging_auto_init_enabled=false`.
- **Note on service providers:** Data processed by infrastructure providers (SMS/email OTP provider, Firebase Cloud Messaging for optional push notifications, S3-compatible private media storage, malware scanner) is processed on your behalf as service providers (not "shared" under Play's Data safety definition, subject to their terms).

## 2. Data types collected

| Play Data Safety Category | Data Type | Collected? | Shared? | Ephemeral? | Optional or Required? | Purpose(s) | Code evidence |
|---|---|---|---|---|---|---|---|
| Personal info | Name | Yes | No | No | Required for family tree profile | App functionality | `person_names` (Nepali & English names) |
| Personal info | Email address | Yes (if email sign-in used) | No | No | Optional / sign-in choice | Account management, App functionality, Security | `account_email_identities` |
| Personal info | Phone number | Yes (if phone sign-in used) | No | No | Optional / sign-in choice | Account management, App functionality, Security | `user_accounts.phone_number` |
| Personal info | Other info (birth/death dates, places, gotra/kuldevata/mool ghar, occupation, education, biography) | Yes | No | No | Optional | App functionality | `persons`, `person_memorials` |
| Location | Approximate location | Yes (only if user opts in to household map) | No | No | Optional | App functionality | `household_locations` rounded to `0.1` degree (never GPS) |
| Location | Precise location | No | No | — | — | — | No location permission in `AndroidManifest.xml` |
| Messages | Other in-app messages | Yes | No | No | Optional (when user sends chat/community text) | App functionality, Fraud/abuse moderation | `chat_messages`, `community_posts`, `community_comments` |
| Photos and videos | Photos | Yes | No | No | Optional | App functionality | Profile photos, community post photos, event photos, chat attachments, claim evidence |
| Photos and videos | Videos | Only if `COMMUNITY_REELS_ENABLED=true` (off by default) | No | No | Optional | App functionality | `community-reel.service.ts` |
| Audio | Voice or sound recordings | Yes | No | No | Optional (only when user records a chat voice note) | App functionality | `VoiceAudio.kt` (`RECORD_AUDIO`), `chat_messages` (`audio/mp4`) |
| Calendar | Calendar events | Yes (in-app family events & RSVPs created by members) | No | No | Optional | App functionality | `calendar_events`, `event_invitations` (does **not** read Android system calendar) |
| App activity | App interactions | Optional (only if `ANALYTICS_ENABLED=true`, default off) | No | No | Optional (user can opt out in Profile privacy; minors excluded) | Analytics | `analytics_events` (HMAC actor key, allowlisted event names, no PII) |
| App info and performance | Diagnostics (error codes in optional analytics) | Only if `ANALYTICS_ENABLED=true` | No | No | Optional | Analytics / App functionality | `error_shown` event in `analytics.ts` |
| Device or other IDs | Device/push token, device platform/label | Yes | No | No | Required for sessions; push token optional | App functionality, Security | `user_sessions`, `devices`, `push_token_registrations` |

## 3. Data types NOT collected
- Contacts / phonebook (app never reads device contacts)
- SMS or call log (OTP is typed by the user; no SMS read permission)
- Precise GPS location
- Financial info / payment info / health & fitness info / web browsing history
- Advertising ID

## 4. Before submitting the Data safety form
1. Set `PUBLIC_HELP_EMAIL` on both the API and the admin web app so `/delete-account`, `/privacy`, `/rules`, and the app all show a real monitored address.
2. Confirm whether `ANALYTICS_ENABLED` will be `true` or `false` at launch and keep the "App interactions" row accurate.
3. Confirm the final release `applicationId` (replace `com.example.kashyap_mobile`) and `targetSdk` (must target **API 36** / Android 16).
4. Review and approve the draft `/privacy` and `/rules` pages (remove the "Draft" banner only after owner sign-off).
5. Complete Play Console **Child safety standards** self-certification (required for apps in the Social category / with user communication features) using the approved `/rules` URL and designated contact email.
6. Confirm the **target audience** is adults (18+) and do not opt into the Families program unless you engage legal review for under-18 requirements.
