import { createHmac, randomInt } from 'crypto';

/** No 0/O, 1/I/L: the code is read aloud and typed by hand. */
export const FAMILY_CODE_ALPHABET = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
export const FAMILY_CODE_LENGTH = 8;
export const FAMILY_CODE_HASH_KEY_MIN_LENGTH = 32;
/** How long a redeemed code lets the account look in that family. */
export const FAMILY_CODE_SCOPE_DAYS = 14;
export const FAMILY_CODE_MAX_LIVE = 10;
export const FAMILY_CODE_MAX_PER_DAY = 20;
export const FAMILY_CODE_MAX_WRONG_TRIES = 10;
export const FAMILY_CODE_TRY_WINDOW_SECONDS = 3600;

export function generateFamilyCode(): string {
  let code = '';
  for (let i = 0; i < FAMILY_CODE_LENGTH; i++) code += FAMILY_CODE_ALPHABET[randomInt(FAMILY_CODE_ALPHABET.length)];
  return code;
}

export function formatFamilyCode(code: string): string {
  return `${code.slice(0, 4)}-${code.slice(4)}`;
}

/** Case, spaces and dashes are ignored. Null when what is left cannot be a code. */
export function normalizeFamilyCode(input: string): string | null {
  if (input.length > 64) return null;
  const code = input.replace(/[\s\p{Pd}]/gu, '').toUpperCase();
  if (code.length !== FAMILY_CODE_LENGTH) return null;
  return [...code].every((c) => FAMILY_CODE_ALPHABET.includes(c)) ? code : null;
}

/** Domain-separated HMAC-SHA256 under the access-invite key; the code itself is never stored. */
export function familyCodeDigest(code: string, hashKey: string): string {
  return createHmac('sha256', hashKey.trim()).update(`family-code:${code}`).digest('hex');
}
