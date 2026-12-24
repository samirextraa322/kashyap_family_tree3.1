import { accountBirthRange, evaluateMutualConsentInvariants } from '../src/modules/genealogy/link-eligibility';
import { selfReportedAdBirthDate } from '../src/modules/profile/minor-policy';

const profile = (calendar: string, value: string) => ({ personalProfile: { birthDate: { calendar, value } } });

describe('birth dates used for family links', () => {
  it('reads AD days as they are and converts BS days', () => {
    expect(selfReportedAdBirthDate({ calendar: 'AD', value: '1993-07-27' })).toBe('1993-07-27');
    expect(selfReportedAdBirthDate({ calendar: 'BS', value: '2050-04-12' })).toBe('1993-07-27');
    expect(selfReportedAdBirthDate({ calendar: 'BS', value: '2050-13-12' })).toBeNull();
    expect(selfReportedAdBirthDate({ calendar: 'BS', value: '1950-01-01' })).toBeNull();
    expect(selfReportedAdBirthDate(undefined)).toBeNull();
  });

  it('prefers the exact day and falls back to the whole recorded year', () => {
    const day = { earliest: '1993-07-27', latest: '1993-07-27' };
    expect(accountBirthRange(profile('BS', '2050-04-12'), { birth_date_ad_text: null, birth_year_bs: 2049 })).toEqual(day);
    const year = accountBirthRange({}, { birth_date_ad_text: null, birth_year_bs: 2020 });
    expect(year?.earliest).toMatch(/^1963-04-1\d$/);
    expect(year?.latest).toMatch(/^1964-04-1\d$/);
    expect(accountBirthRange({}, { birth_date_ad_text: null, birth_year_bs: null })).toBeNull();
  });

  it('sends an age gap that is only possibly right to a reviewer', () => {
    const check = (child: string) => evaluateMutualConsentInvariants({
      parentDobAd: '1963-04-14', parentDobLatestAd: '1964-04-12', childDobAd: child,
      parentSex: 'MALE', existingVerifiedParents: [], hasOpenConflict: false, parentBranchId: 'b', mutualConsentBranches: 'ALL',
    });
    expect(check('1993-07-27').eligible).toBe(true);
    expect(check('1978-10-01').reason).toBe('AGE_GAP_OUT_OF_RANGE'); // 14 or 15 years
    expect(check('2023-10-01').reason).toBe('AGE_GAP_OUT_OF_RANGE'); // 59 or 60 years
  });
});
