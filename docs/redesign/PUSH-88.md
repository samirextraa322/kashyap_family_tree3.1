# PUSH-88 — phone notice kind codes

Branch `agent/PUSH-88`; no commit, push, migration or feature flag change.

Version 79 is the first app that carries PUSH-88. It recognises `data.kind` before words.
This is the compatibility boundary: words may change for that release and later
releases that know the particular code. No numeric release/build has been
assigned here (`pubspec.yaml` still says `1.0.0+1`); the manager must record the
actual shipped version before changing server copy. Versions 57–78 still need
the exact old words. Sending codes alone does not make a global wording change
safe while those apps remain supported.

An old app ignores `kind` and matches the unchanged body as before. If future
copy changes, an old app can classify it as `other`; its existing authenticated
delivery-target lookup may still open the exact target, otherwise its fallback
is the inbox. This change preserves every existing visible word and field.

## Contract and privacy

`services/api/src/modules/notifications/push-kinds.ts` is the wire registry:
fixed event prefixes map to coarse kinds already disclosed by the visible text.
The default is `other`. Voice/text messages share `chat`; reminder variants
share `event_reminder`; no user data influences a code. Never rename a shipped
code. Server coverage checks the registry against every `push-text.ts` prefix;
the mobile repository-file test checks every mapping against the legacy body
meaning, including both languages via the existing neighbour test.

Only `kind` is added to FCM data. Existing `deliveryId` and optional `familyId`
remain. Existing family-scoped sending already uses a family-name title; this
job neither introduces nor removes it. That existing exception to the general
lock-screen privacy rule needs manager awareness: the payload was not entirely
free of identifiers or family names before this task. No new names, IDs, titles,
content, dates or destinations are added. Exact payload assertions were extended
by that one field, including the general fallback. Byte-size tests check all
fixed bodies in all language modes against 4096 bytes (notification plus data);
provider tests also check the actual emitted reminder payload. Existing optional
family title size/validation is unchanged; these tests do not claim a bound on
arbitrary family names.

## Whole path

The dispatcher chooses audiences, preferences and channels; `push-delivery.service.ts`
loads the stored event type and sends through `provider.send`. The batch service
loads the event type and language into `PushBatchItem` and calls `sendBatch`.
Both FCM paths use the same fixed registry and existing `pushText` function.
Authorization, delivery IDs, timing, recipients and delivery targets are unchanged.

`FirebasePushSource` passes `data.kind` at all three SDK boundaries:
`getInitialMessage` (closed-app tap), `onMessageOpenedApp` (background tap), and
`onMessage` (foreground). Recognised string codes win; absent, unknown or
non-string codes use the unchanged word list. Unknown words produce `other`.
The router retains the session/MFA checks and pulses. The foreground notice
still says “New notification available” with Open in the selected language;
Open uses the captured kind and delivery ID. `pushDestination` still asks the
server for an authorized target first, then uses its existing fallback rules.

Background display remains Firebase/OS notification display: there is no app
background-message handler or custom notification renderer. Neither provider
sets Android `channel_id`, nor does the manifest set a default notification
channel or the app create one. Channel selection remains the Firebase SDK/OS
fallback; no routing code is used to select a channel. Real device confirmation
belongs to the manager.

## Files and verification

Production: `push-kinds.ts`, `push-text.ts` (export existing table for exhaustive
tests only), `fcm-push.provider.ts`, `native_push_inbox_router.dart`,
`firebase_push_source.dart`. Tests: `push-text.spec.ts`,
`fcm-push.provider.spec.ts`, and new mobile `push_kind_code_test.dart` next to
the router tests. No shared module/package/config files changed.

API `tsc --noEmit -p tsconfig.json` passed through the heavy-command wrapper.
Targeted Jest run: push-text, FCM provider, push-batch, and all architecture
specs: 10 suites / 71 tests passed. The two PUSH-88 provider cases were also
run with the HEAD provider temporarily restored: both failed specifically on
missing `data.kind` (exit 1); the edited provider was restored afterwards.
Mobile tests are authored, not executed; no mobile failing-before runtime
proof is claimed. Their known-code and SDK-boundary cases reject the old
implementation (which also lacks the named `code` argument).

`git diff --check` passed. No Flutter/analyzer, database/integration tests,
browser, internet, device, real background display, cold launch or Android
channel test was run; these are left to the manager. No install or full suite
was run. Existing untracked Windows-style package-store directory was untouched.
Commit SHA: none, as instructed.
