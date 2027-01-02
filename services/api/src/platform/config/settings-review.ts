/**
 * CONFIG-97: settings which would only fail later, in front of a family: a number that is silently
 * replaced, a key nothing can read, a switch whose other half is missing. Every line names the setting
 * and never its value. These are warnings, except under REAL_PRODUCTION=true where those marked `stop`
 * are added to app-config's list of problems. See docs/redesign/CONFIG-97.md.
 */
import { fcmServiceAccountUsable } from '../../modules/notifications/fcm-credentials';
import { pushTokenKeysUsable } from '../../modules/notifications/push-token.crypto';
import { importContactKeyUsable } from '../../modules/genealogy-import/import-contact-storage';
import { liveKitProblems } from '../../modules/chat/chat-media.config';
import { apiDocsEnabled } from './api-docs';
import { envNotOff, envOn, NUMBER_SETTINGS, NumberSetting, readNumber } from './env-read';
import { qrJoinEnabled } from './qr-join';

export interface SettingFinding { name: string; problem: string; stop: boolean }

const DEPLOYED = ['staging', 'production'];

export function reviewSettings(env: NodeJS.ProcessEnv): SettingFinding[] {
  const found: SettingFinding[] = [];
  const add = (name: string, problem: string, stop = true) => { found.push({ name, problem, stop }); };
  const has = (name: string) => !!(env[name] ?? '').trim();
  const long = (name: string) => (env[name] ?? '').trim().length >= 32;
  const deployed = DEPLOYED.includes(env.NODE_ENV ?? '');

  for (const name of Object.keys(NUMBER_SETTINGS) as NumberSetting[]) {
    const { state } = readNumber(name, env);
    const { lowest, highest, fallback } = NUMBER_SETTINGS[name];
    // An empty call limit refuses calls; every other empty number means "not set".
    const refused = name === 'CHAT_CALL_PARTICIPANT_LIMIT' && (state === 'bad' || (state === 'empty' && envOn('CHAT_CALLS_ENABLED', env)));
    if (refused) add(name, `is not a whole number from ${lowest} to ${highest}; calls are refused`);
    else if (state === 'bad' && name !== 'CHAT_CALL_PARTICIPANT_LIMIT') {
      add(name, `is not a whole number from ${lowest} to ${highest}; ${fallback} is used instead`);
    }
  }

  // Push is optional, as chat and the app work without it: never a reason to stop.
  const push = env.PUSH_PROVIDER === 'fcm';
  if (push && !fcmServiceAccountUsable(env.FCM_SERVICE_ACCOUNT_JSON ?? '')) {
    add('FCM_SERVICE_ACCOUNT_JSON', 'is missing or is not a service account key that can be used; no phone gets a notification', false);
  }
  if ((push || has('PUSH_TOKEN_KEYS_JSON') || has('PUSH_TOKEN_ACTIVE_KEY_ID')) && !pushTokenKeysUsable(env)) {
    add('PUSH_TOKEN_KEYS_JSON', 'with PUSH_TOKEN_ACTIVE_KEY_ID does not give a usable key; phones cannot register for notifications', false);
  }
  if (deployed && env.PUSH_PROVIDER === 'gateway') add('PUSH_PROVIDER', 'gateway delivers nothing on a deployed server', false);

  if ((has('IMPORT_CONTACTS_ENCRYPTION_KEY') || has('IMPORT_CONTACTS_ENCRYPTION_KEYS_JSON') || has('IMPORT_CONTACTS_ENCRYPTION_ACTIVE_KEY_ID'))
    && !importContactKeyUsable(env)) {
    add('IMPORT_CONTACTS_ENCRYPTION_KEY', 'or its key ring cannot be used; private contacts cannot be imported');
  }
  const mfa = env.MFA_ENCRYPTION_KEY ?? '';
  if (env.NODE_ENV === 'production' && (Buffer.from(mfa, 'base64').length !== 32 || Buffer.from(mfa, 'base64').toString('base64') !== mfa)) {
    add('MFA_ENCRYPTION_KEY', 'is not 32 bytes written in base64; the admin second sign-in step fails');
  }

  // Sending sign-in letters. A development machine with nothing set is left alone.
  const provider = env.EMAIL_PROVIDER ?? '';
  const pilot = envOn('AUTH_EMAIL_PILOT_ENABLED', env);
  if (provider !== 'capture' && (deployed || pilot || provider !== '')) {
    const key = provider === 'resend' ? 'RESEND_API_KEY' : 'EMAIL_API_KEY';
    if (!env[key]) add(key, 'is missing; no sign-in code can be sent');
    if (!env.EMAIL_SENDER) add('EMAIL_SENDER', 'is missing; no sign-in code can be sent');
  }
  if (provider === 'capture' && !['development', 'test'].includes(env.NODE_ENV ?? '')) {
    add('EMAIL_PROVIDER', 'the test option that keeps letters is ignored here and Brevo is used');
  }
  if (pilot && (env.EMAIL_OTP_HASH_KEY ?? '').length < 32) add('EMAIL_OTP_HASH_KEY', 'is needed by AUTH_EMAIL_PILOT_ENABLED; email sign-in is unavailable');

  if (envOn('QR_JOIN_ENABLED', env) && !envOn('RELATIVE_INVITES_ENABLED', env)) {
    add('QR_JOIN_ENABLED', 'is on but RELATIVE_INVITES_ENABLED is not, so joining by QR code stays off');
  }
  if (envOn('FAMILY_CODE_JOIN_ENABLED', env) && !long('ACCESS_INVITE_HASH_KEY')) {
    add('ACCESS_INVITE_HASH_KEY', 'is needed by FAMILY_CODE_JOIN_ENABLED; family codes do not work');
  }
  if (envOn('CHAT_CALLS_ENABLED', env) && !envOn('CHAT_MEDIA_ENABLED', env)) {
    add('CHAT_MEDIA_ENABLED', 'is not on but CHAT_CALLS_ENABLED is, so calls carry no sound or picture');
  }
  for (const name of liveKitProblems(env)) add(name, 'is missing or wrong for call media');
  return found;
}

/** Features as the running code judges them, by the name of their switch. */
const FEATURES: Array<[string, (env: NodeJS.ProcessEnv) => boolean]> = [
  ...['AUTH_EMAIL_PILOT_ENABLED', 'AUTH_EMAIL_PILOT_OPEN', 'AUTH_ACCESS_INVITES_ENFORCED', 'RELATIVE_INVITES_ENABLED',
    'FAMILIES_START_ENABLED', 'FAMILIES_CONNECT_ENABLED', 'FAMILY_SEVERAL_ENABLED', 'FAMILY_COMMON_ANCESTOR_ENABLED', 'FAMILY_BRANCHES_ENABLED',
    'FAMILY_CODE_JOIN_ENABLED', 'FAMILY_DISTANT_JOIN_ENABLED', 'FAMILY_CODE_TREE_HIDE_MINORS', 'CHAT_CALLS_ENABLED',
    'CHAT_MEDIA_ENABLED', 'CHAT_BREAK_GLASS_ENABLED', 'COMMUNITY_REELS_ENABLED', 'COMMUNITY_POSTS_AUTO_PUBLISH',
    'COMMUNITY_REACTION_COUNTS_PUBLIC', 'BIRTHDAY_NOTIFICATIONS_ENABLED', 'SHRADDHA_REMINDERS_ENABLED',
    'CALENDAR_REMINDER_EDGES_ENABLED', 'MIN_AGE_ENFORCEMENT_ENABLED', 'ANALYTICS_ENABLED', 'RETENTION_PURGE_ENABLED',
    'IMPORT_PROMOTION_ENABLED'].map((name): [string, (env: NodeJS.ProcessEnv) => boolean] => [name, env => envOn(name, env)]),
  ['AUTH_ADMIN_MFA_ENFORCED', env => envNotOff('AUTH_ADMIN_MFA_ENFORCED', env)],
  ['CHAT_INLINE_ATTACHMENTS_ENABLED', env => envNotOff('CHAT_INLINE_ATTACHMENTS_ENABLED', env)],
  ['QR_JOIN_ENABLED', env => qrJoinEnabled(env)],
  ['API_DOCS_ENABLED', env => apiDocsEnabled(env.NODE_ENV || 'development', env)],
  ['PUSH_PROVIDER', env => env.PUSH_PROVIDER === 'fcm' && fcmServiceAccountUsable(env.FCM_SERVICE_ACCOUNT_JSON ?? '') && pushTokenKeysUsable(env)],
];

/** One line for the start of the log: names only. */
export function settingsSummary(env: NodeJS.ProcessEnv, found: SettingFinding[]): string {
  const on: string[] = [], off: string[] = [];
  for (const [name, enabled] of FEATURES) (enabled(env) ? on : off).push(name);
  const look = [...new Set(found.map(f => f.name))];
  return `SETTINGS on: ${on.join(', ') || 'none'} | off: ${off.join(', ') || 'none'} | to look at: ${look.length}${look.length ? ` (${look.join(', ')})` : ''}`;
}
