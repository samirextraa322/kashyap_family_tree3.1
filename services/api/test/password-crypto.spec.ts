import {
  DUMMY_PASSWORD_HASH,
  hashPassword,
  normalizePassword,
  validateNewPassword,
  verifyPassword,
} from '../src/modules/auth/email/password.crypto';

describe('AUTH-1 password crypto and policy', () => {
  it('stores scrypt$15$8$3 with 16-byte random salt and 32-byte key', async () => {
    const first = await hashPassword('river-lantern-42');
    const second = await hashPassword('river-lantern-42');
    expect(first).not.toBe(second);

    const parts = first.split('$');
    expect(parts).toHaveLength(6);
    expect(parts.slice(0, 4)).toEqual(['scrypt', '15', '8', '3']);
    expect(Buffer.from(parts[4], 'base64')).toHaveLength(16);
    expect(Buffer.from(parts[5], 'base64')).toHaveLength(32);

    expect(await verifyPassword('river-lantern-42', first)).toBe(true);
    expect(await verifyPassword('river-lantern-43', first)).toBe(false);
  }, 30000);

  it('normalizes with NFKC without trimming whitespace', async () => {
    // Full-width "Ａ" (U+FF21) normalizes to ASCII "A" under NFKC.
    const stored = await hashPassword('  \uFF21bCdefg1  ');
    expect(normalizePassword('  \uFF21bCdefg1  ')).toBe('  AbCdefg1  ');
    expect(await verifyPassword('  AbCdefg1  ', stored)).toBe(true);
    expect(await verifyPassword('AbCdefg1', stored)).toBe(false);
  }, 30000);

  it('returns false on malformed stored hashes and keeps dummy hash valid', async () => {
    expect(await verifyPassword('anything-at-all', '')).toBe(false);
    expect(await verifyPassword('anything-at-all', 'bcrypt$12$abc$def')).toBe(false);
    expect(await verifyPassword('anything-at-all', 'scrypt$14$8$3$AAAA$BBBB')).toBe(false);
    expect(await verifyPassword('anything-at-all', 'scrypt$15$8$3$short$short')).toBe(false);
    expect(await verifyPassword('anything-at-all', 'scrypt$15$8$3$***$***')).toBe(false);

    const dummyParts = DUMMY_PASSWORD_HASH.split('$');
    expect(dummyParts.slice(0, 4)).toEqual(['scrypt', '15', '8', '3']);
    expect(Buffer.from(dummyParts[4], 'base64')).toHaveLength(16);
    expect(Buffer.from(dummyParts[5], 'base64')).toHaveLength(32);
    expect(await verifyPassword('not-the-dummy-secret', DUMMY_PASSWORD_HASH)).toBe(false);
  }, 30000);

  it('enforces length (after NFKC), email inequality and common password rules without forced symbols', () => {
    expect(validateNewPassword('short', 'member@example.org').ok).toBe(false);
    expect(validateNewPassword('a'.repeat(129), 'member@example.org').ok).toBe(false);
    expect(validateNewPassword('Member@Example.Org', 'member@example.org').ok).toBe(false);

    // Common passwords rejected case-insensitively
    for (const weak of [
      '12345678',
      'password',
      'Password1',
      'qwertyui',
      '11111111',
      'nepal123',
      '123456789',
      '1234567890',
    ]) {
      expect(validateNewPassword(weak, 'member@example.org').ok).toBe(false);
    }

    // Eight simple letters without symbols accepted; spaces are preserved.
    expect(validateNewPassword('marigold', 'member@example.org')).toEqual({
      ok: true,
      normalized: 'marigold',
    });
    expect(validateNewPassword('  leafy ', 'member@example.org')).toEqual({
      ok: true,
      normalized: '  leafy ',
    });
    expect(validateNewPassword('a'.repeat(128), 'member@example.org').ok).toBe(true);
  });
});
