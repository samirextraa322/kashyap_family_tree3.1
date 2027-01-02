/**
 * CONFIG-97: the one place a switch or a number is read from the settings, so "on" means the same
 * everywhere. A switch is on only when it is exactly `true`; one that is on by default is off only when
 * it is exactly `false`. app-config.ts refuses any other spelling at start.
 * test/config-97-env-reads.spec.ts keeps new code from reading these settings any other way.
 */

/** Exactly `true`. */
export const envOn = (name: string, env: NodeJS.ProcessEnv = process.env): boolean => env[name] === 'true';

/** Anything but exactly `false`: for protections that are on unless switched off. */
export const envNotOff = (name: string, env: NodeJS.ProcessEnv = process.env): boolean => env[name] !== 'false';

/** Whether anything, even an empty value, was supplied. */
export const envSet = (name: string, env: NodeJS.ProcessEnv = process.env): boolean => env[name] !== undefined;

/** Numbers read directly by the code. Settings only read through AppConfig have their limits in app-config.ts. */
export const NUMBER_SETTINGS = {
  DB_PORT: { lowest: 1, highest: 65535, fallback: 5434 },
  REDIS_PORT: { lowest: 1, highest: 65535, fallback: 6379 },
  CLAMAV_PORT: { lowest: 1, highest: 65535, fallback: 3310 },
  DB_POOL_MAX: { lowest: 2, highest: 100, fallback: 20 },
  REPORT_QUOTA_PER_HOUR: { lowest: 1, highest: 1000, fallback: 20 },
  CHAT_SOCKET_MAX_CONNECTIONS: { lowest: 100, highest: 20000, fallback: 500 },
  CHAT_CALL_PARTICIPANT_LIMIT: { lowest: 2, highest: 50, fallback: 6 },
} as const;
export type NumberSetting = keyof typeof NUMBER_SETTINGS;

/** `bad` is a supplied value that is no whole number inside the limits; `value` is then the fallback. */
export function readNumber(name: NumberSetting, env: NodeJS.ProcessEnv = process.env):
  { state: 'unset' | 'empty' | 'ok' | 'bad'; value: number } {
  const { lowest, highest, fallback } = NUMBER_SETTINGS[name];
  const raw = env[name];
  if (raw === undefined) return { state: 'unset', value: fallback };
  if (raw === '') return { state: 'empty', value: fallback };
  const value = Number(raw);
  return Number.isInteger(value) && value >= lowest && value <= highest
    ? { state: 'ok', value } : { state: 'bad', value: fallback };
}

export const envNumber = (name: NumberSetting, env: NodeJS.ProcessEnv = process.env): number => readNumber(name, env).value;
