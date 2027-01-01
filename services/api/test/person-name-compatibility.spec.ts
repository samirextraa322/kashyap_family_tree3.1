import { validatePersonNames } from '../src/modules/genealogy/validate-person-names';

describe('DEFECT-02 name compatibility', () => {
  it.each([
    { language: 'en', firstName: 'Fictional', lastName: '', fullName: 'Fictional' },
    { language: 'ne', firstName: 'कल्पना', lastName: '', fullName: 'कल्पना' },
    { language: 'ne', firstName: 'कल्पना', lastName: 'काल्पनिक', fullName: 'कल्पना काल्पनिक' },
  ])('accepts one recorded name without requiring English or a surname: $language $fullName', (name) => {
    expect(() => validatePersonNames([name], true)).not.toThrow();
    expect(() => validatePersonNames([name], false)).not.toThrow();
  });
});
