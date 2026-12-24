import { FAMILY_CODE_ALPHABET, familyCodeDigest, formatFamilyCode, generateFamilyCode, normalizeFamilyCode } from '../src/modules/genealogy/family-code.policy';

describe('family code policy', () => {
  it('makes 8 unambiguous characters and ignores case, spaces and dashes on input', () => {
    for (let i = 0; i < 200; i++) {
      const code = generateFamilyCode();
      expect(code).toHaveLength(8);
      expect([...code].every((c) => FAMILY_CODE_ALPHABET.includes(c))).toBe(true);
      expect(normalizeFamilyCode(` ${formatFamilyCode(code).toLowerCase()} `)).toBe(code);
    }
    expect(normalizeFamilyCode('abcd – efgh')).toBe('ABCDEFGH');
    expect(FAMILY_CODE_ALPHABET).not.toMatch(/[01OIL]/);
  });

  it('refuses anything that cannot be a code', () => {
    for (const input of ['', 'ABCD-EFG', 'ABCD-EFGHJ', 'ABCD-EFG0', 'ABCD-EFGO', 'x'.repeat(500)]) {
      expect(normalizeFamilyCode(input)).toBeNull();
    }
  });

  it('digests under its own purpose', () => {
    const key = 'k'.repeat(32);
    expect(familyCodeDigest('ABCDEFGH', key)).toMatch(/^[0-9a-f]{64}$/);
    expect(familyCodeDigest('ABCDEFGH', key)).not.toBe(familyCodeDigest('ABCDEFGJ', key));
  });
});
