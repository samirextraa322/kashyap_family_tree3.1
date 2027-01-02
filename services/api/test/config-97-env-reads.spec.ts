import { readFileSync } from 'fs';
import { join, relative, sep } from 'path';
import { SRC, sourceFiles } from './architecture/scan';

/**
 * CONFIG-97: switches and numbers are read through platform/config/env-read.ts (or AppConfig), so that
 * one spelling means one thing everywhere. The exceptions below may only get shorter.
 */
const EXCEPTIONS = [
  // Both only ask whether a limit was set at all, inside a decorator which runs before AppConfig exists.
  'modules/auth/access-invites/access-invites.controller.ts THROTTLE_LIMIT',
  'modules/notifications/notifications.controller.ts THROTTLE_LIMIT',
];

const source = (file: string) => readFileSync(file, 'utf8').replace(/\/\*[\s\S]*?\*\//g, '').replace(/(^|\s)\/\/.*$/gm, '$1');

/** The names app-config.ts knows as switches or numbers, and those env-read.ts reads. */
function knownNames(): string[] {
  const config = source(join(SRC, 'platform/config/app-config.ts'));
  const flags = /const BOOLEAN_FLAGS = \[([\s\S]*?)\] as const/.exec(config)![1].match(/[A-Z][A-Z0-9_]+/g)!;
  const numbers = [...config.matchAll(/^\s+([A-Z][A-Z0-9_]+):.*\bint\(/gm)].map(m => m[1]);
  return [...new Set([...flags, ...numbers, 'DB_POOL_MAX', 'REPORT_QUOTA_PER_HOUR', 'CHAT_SOCKET_MAX_CONNECTIONS', 'CHAT_CALL_PARTICIPANT_LIMIT'])];
}

function directReads(text: string, names: string[]): string[] {
  const env = String.raw`(?:process\.env|\benv)`;
  const key = String.raw`(?:\.\s*([A-Z][A-Z0-9_]*)\b|\[\s*['"]([A-Z][A-Z0-9_]*)['"]\s*\])`;
  const found: string[] = [];
  for (const m of text.matchAll(new RegExp(env + key, 'g'))) if (names.includes(m[1] ?? m[2])) found.push(m[1] ?? m[2]);
  // A new switch or number nobody has listed yet: compared with true/false and the like, or turned into a number.
  const looksLike = [
    new RegExp(env + key + String.raw`(?:\s*\?\?\s*['"][^'"]*['"])?\s*\)?\s*[!=]==?\s*['"](?:true|false|TRUE|FALSE|True|False|1|0|yes|no|on|off)['"]`, 'g'),
    new RegExp(String.raw`(?:\bNumber|\bparseInt|\bparseFloat)\(\s*` + env + key, 'g'),
  ];
  for (const pattern of looksLike) for (const m of text.matchAll(pattern)) found.push(m[1] ?? m[2]);
  return [...new Set(found)];
}

describe('CONFIG-97 settings are read through the helpers', () => {
  const names = knownNames();

  it('has no direct read of a switch or number beyond the listed exceptions', () => {
    // The scan itself notices every way of reading them around the helpers.
    const sample = `process.env.SEED_ADMINS; env['PUSH_BATCH_SIZE']; process.env.NEW_THING === 'yes';
      Number(process.env.NEW_LIMIT ?? '6'); parseInt(env.NEW_PORT || '1', 10); envOn('SEED_ADMINS'); process.env.NODE_ENV === 'test';`;
    expect(directReads(sample, names).sort()).toEqual(['NEW_LIMIT', 'NEW_PORT', 'NEW_THING', 'PUSH_BATCH_SIZE', 'SEED_ADMINS']);
    const found = sourceFiles()
      .filter(file => !file.endsWith(join('platform', 'config', 'env-read.ts')))
      .flatMap(file => directReads(source(file), names).map(name => `${relative(SRC, file).split(sep).join('/')} ${name}`));
    expect(found.sort()).toEqual([...EXCEPTIONS].sort());
    expect(EXCEPTIONS.length).toBeLessThanOrEqual(2);
  });
});
