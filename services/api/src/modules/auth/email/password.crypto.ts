import { randomBytes, scrypt as scryptCallback, timingSafeEqual } from 'crypto';

const SCRYPT_LOG_N = 15;
const SCRYPT_N = 2 ** SCRYPT_LOG_N;
const SCRYPT_R = 8;
const SCRYPT_P = 3;
const SCRYPT_SALT_BYTES = 16;
const SCRYPT_KEY_BYTES = 32;
const SCRYPT_MAXMEM = 64 * 1024 * 1024;
const SCRYPT_PREFIX = 'scrypt';

const MIN_PASSWORD_LENGTH = 8;
const MAX_PASSWORD_LENGTH = 128;

// Precomputed valid scrypt hash of a discarded random value with identical parameters.
// Used to equalize work on login when an address is unknown or has no password set.
export const DUMMY_PASSWORD_HASH =
  'scrypt$15$8$3$imWCorJkpVai3x4yUIjHZg==$pycIcIqUqdHzmP6KHBxRgCEc9KbigUafQnlcjACrNrc=';

const COMMON_PASSWORDS = new Set([
  '12345678',
  'password',
  'password1',
  'qwertyui',
  '11111111',
  'nepal123',
  '123456789',
  '1234567890',
  'qwerty123',
  '12341234',
  '00000000',
  '87654321',
  'iloveyou',
  'sunshine',
  'football',
  'admin123',
  'welcome1',
  'letmein1',
  'passw0rd',
  'kathmandu',
  'nepal1234',
  'abc12345',
  'aaaaaaaa',
  '98765432',
  '987654321',
]);

export function normalizePassword(value: string): string {
  return value.normalize('NFKC');
}

export type PasswordValidationResult =
  | { ok: true; normalized: string; message?: undefined }
  | { ok: false; normalized?: undefined; message: string };

export function validateNewPassword(rawPassword: string, email: string): PasswordValidationResult {
  const normalized = normalizePassword(rawPassword);
  if (normalized.length < MIN_PASSWORD_LENGTH || normalized.length > MAX_PASSWORD_LENGTH) {
    return {
      ok: false,
      message: `Password must be between ${MIN_PASSWORD_LENGTH} and ${MAX_PASSWORD_LENGTH} characters`,
    };
  }
  const lower = normalized.toLowerCase();
  if (lower === email.trim().toLowerCase()) {
    return {
      ok: false,
      message: 'Password cannot be the same as your email address',
    };
  }
  if (COMMON_PASSWORDS.has(lower)) {
    return {
      ok: false,
      message: 'Choose a less common password',
    };
  }
  return { ok: true, normalized };
}

function deriveKey(password: string, salt: Buffer, keyLen: number): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    scryptCallback(
      password,
      salt,
      keyLen,
      { N: SCRYPT_N, r: SCRYPT_R, p: SCRYPT_P, maxmem: SCRYPT_MAXMEM },
      (err, derived) => {
        if (err) {
          reject(err);
          return;
        }
        resolve(derived);
      },
    );
  });
}

function decodeCanonicalBase64(value: string, expectedBytes: number): Buffer | null {
  if (!value || !/^[A-Za-z0-9+/]+={0,2}$/.test(value)) return null;
  const buf = Buffer.from(value, 'base64');
  if (buf.length !== expectedBytes || buf.toString('base64') !== value) return null;
  return buf;
}

interface ParsedScryptHash {
  salt: Buffer;
  hash: Buffer;
}

function parseStoredHash(stored: string): ParsedScryptHash | null {
  if (typeof stored !== 'string') return null;
  const parts = stored.split('$');
  if (parts.length !== 6) return null;
  const [prefix, logN, r, p, saltB64, hashB64] = parts;
  if (
    prefix !== SCRYPT_PREFIX ||
    logN !== String(SCRYPT_LOG_N) ||
    r !== String(SCRYPT_R) ||
    p !== String(SCRYPT_P)
  ) {
    return null;
  }
  const salt = decodeCanonicalBase64(saltB64, SCRYPT_SALT_BYTES);
  const hash = decodeCanonicalBase64(hashB64, SCRYPT_KEY_BYTES);
  if (!salt || !hash) return null;
  return { salt, hash };
}

export async function hashPassword(rawPassword: string): Promise<string> {
  const normalized = normalizePassword(rawPassword);
  const salt = randomBytes(SCRYPT_SALT_BYTES);
  const derived = await deriveKey(normalized, salt, SCRYPT_KEY_BYTES);
  return `${SCRYPT_PREFIX}$${SCRYPT_LOG_N}$${SCRYPT_R}$${SCRYPT_P}$${salt.toString('base64')}$${derived.toString('base64')}`;
}

export async function verifyPassword(rawPassword: string, stored: string): Promise<boolean> {
  const parsed = parseStoredHash(stored);
  if (!parsed) return false;
  const normalized = normalizePassword(rawPassword);
  const derived = await deriveKey(normalized, parsed.salt, parsed.hash.length);
  if (derived.length !== parsed.hash.length) return false;
  return timingSafeEqual(derived, parsed.hash);
}
