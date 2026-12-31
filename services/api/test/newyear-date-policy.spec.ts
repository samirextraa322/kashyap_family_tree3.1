import { LivingStatus } from '@kashyap/contracts';
import { adToBs } from '@kashyap/localization';
import { isLivingMinor, livingMinorSql } from '../src/common/privacy/known-minor';
import { claimDecidableAlone } from '../src/database/repositories/addition-reviewers';
import { PrivacyEngineService } from '../src/modules/genealogy/privacy/privacy-engine.service';
import { birthdayEligibleSubject, nextNptDate } from '../src/modules/calendar/birthday-policy';
import { todayInNepal, isMinor } from '../src/modules/profile';
import { birthDateAtAge, freezeDate, yearsBefore } from './helpers/date-fixture';

afterEach(() => jest.useRealTimers());

it('IAM-08: 18 begins at Nepal new year before the UTC year changes', () => {
  const privacy = new PrivacyEngineService();
  for (const [instant, minor] of [['2026-12-31T18:14:59.999Z', true], ['2026-12-31T18:15:00Z', false], ['2026-12-31T23:59:59Z', false]] as const) {
    const now = new Date(instant);
    expect(isMinor('2009-01-01', todayInNepal(now))).toBe(minor);
    expect(isLivingMinor({ birth_date_ad: '2009-01-01', living_status: 'LIVING' }, now)).toBe(minor);
    expect(privacy.isMinorOrUncertainAge({ birth_date_ad: '2009-01-01', living_status: LivingStatus.LIVING }, now)).toBe(minor);
  }
});

it('SOLO-50: claim review uses the same Nepal age cutoff, including BS, rather than the database day', async () => {
  freezeDate('2026-12-31T20:45:00Z');
  const query = jest.fn().mockResolvedValue({ rows: [] });
  expect(await claimDecidableAlone({ query }, 'fictional-claim', 'fictional-admin')).toBe(false);
  const sql = String(query.mock.calls[0][0]);
  expect(sql).toContain(livingMinorSql('t', new Date('2026-12-31T20:45:00Z')));
  expect(sql).toContain("DATE '2009-01-01'");
  expect(sql).not.toContain('CURRENT_DATE');
});

it('LIFE-01: year-only birth stays unavailable on January 1; an exact January 1 remains eligible', () => {
  const subject = { livingStatus: 'LIVING', isArchived: false, privacyRedactedAt: null, birthDateAd: null };
  expect(birthdayEligibleSubject(subject)).toBe(false);
  expect(birthdayEligibleSubject({ ...subject, birthDateAd: '1980-01-01' })).toBe(true);
  expect(nextNptDate(new Date('2026-12-31T20:45:00Z'), 0)).toBe('2027-01-01');
});

it('date fixtures retain valid Gregorian dates across February 29 and year changes', () => {
  expect(yearsBefore(18, new Date('2028-02-29T00:00:00Z'))).toBe('2010-02-28');
  expect(yearsBefore(16, new Date('2100-02-28T00:00:00Z'))).toBe('2084-02-28');
  expect(yearsBefore(17, new Date('2027-01-01T00:00:00Z'))).toBe('2010-01-01');
});

it('BS conversion follows the Nepal date across the AD year boundary without treating it as BS new year', () => {
  expect(adToBs(new Date('2026-12-31T18:15:00Z'))).toEqual(adToBs(new Date('2027-01-01T06:00:00Z')));
  expect(adToBs(new Date('2026-12-31T18:14:59Z'))).not.toEqual(adToBs(new Date('2026-12-31T18:15:00Z')));
});

it.each(['2028-02-27T20:45:00Z', '2028-02-28T20:45:00Z', '2028-02-29T20:45:00Z', '2026-12-31T20:45:00Z'])(
  'IAM-08: boundary fixtures stay under/over age around %s', (instant) => {
    const now = new Date(instant), today = todayInNepal(now);
    expect(isMinor(birthDateAtAge(18, 1, now), today)).toBe(true);
    expect(isMinor(birthDateAtAge(18, 0, now), today)).toBe(false);
    expect(isMinor(birthDateAtAge(18, -1, now), today)).toBe(false);
  },
);

it('reproduces the QR-JOIN UTC-year fixture mistake at the reported instant', () => {
  const prior = process.env.TZ;
  process.env.TZ = 'UTC';
  try {
    freezeDate('2026-12-31T20:45:00Z');
    // GitHub runs in UTC: getFullYear there is the UTC year. Jest does not change its native zone mid-run.
    const oldBirth = `${new Date().getUTCFullYear() - 17}-01-01`;
    expect(oldBirth).toBe('2009-01-01');
    expect(isMinor(oldBirth, todayInNepal())).toBe(false);
    expect(isMinor(birthDateAtAge(17, 0), todayInNepal())).toBe(true);
  } finally {
    if (prior === undefined) delete process.env.TZ; else process.env.TZ = prior;
  }
});
