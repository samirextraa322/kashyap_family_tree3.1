import { capabilities } from '../src/modules/capabilities/capabilities';
import { maskedContact } from '../src/modules/claims/relative-invitations.policy';
import { isProtectedOrUnder } from '../src/common/privacy/known-minor';
import { ConfigValidationError, loadAppConfig } from '../src/platform/config/app-config';
import { assertRelativeInvitesEnabled, joinLink, relativeInvitesEnabled } from '../src/platform/config/relative-invites';
import { notificationCategoryEnabled } from '../src/modules/notifications/notification-policy';

describe('Invitations to relatives: switch, link and small rules', () => {
  const env = process.env;
  afterEach(() => { process.env = env; });

  it('is off unless the switch is exactly "true", and then answers like a missing route', () => {
    expect(relativeInvitesEnabled({})).toBe(false);
    expect(relativeInvitesEnabled({ RELATIVE_INVITES_ENABLED: 'TRUE' })).toBe(false);
    expect(capabilities({}).relativeInvites).toBe(false);
    expect(capabilities({ RELATIVE_INVITES_ENABLED: 'true' }).relativeInvites).toBe(true);
    process.env = { ...env, RELATIVE_INVITES_ENABLED: 'false' };
    expect(() => assertRelativeInvitesEnabled()).toThrow('Not Found');
  });

  it('puts the token after # only, on the configured host', () => {
    const token = 'A'.repeat(43);
    const url = new URL(joinLink(token, { JOIN_LINK_HOST: 'family.example.com' }));
    expect(url.host).toBe('family.example.com');
    expect(url.pathname + url.search).toBe('/join');
    expect(url.hash).toBe(`#${token}`);
    for (const bad of ['https://family.example.com', 'family.example.com/join', 'evil']) {
      expect(() => loadAppConfig({ JOIN_LINK_HOST: bad })).toThrow(ConfigValidationError);
    }
  });

  it('masks the contact the inviter is shown', () => {
    expect(maskedContact('sita.fictional@example.test', null)).toBe('s…@e…test');
    expect(maskedContact(null, '+9779800000021')).toBe('…21');
    expect(maskedContact(null, null)).toBeNull();
  });

  it('treats a possibly too young record as a child, and a missing date as no reason to block', () => {
    const now = new Date('2026-12-25T06:00:00Z');
    expect(isProtectedOrUnder({}, 16, now)).toBe(false);
    expect(isProtectedOrUnder({ is_minor_protected: true }, 16, now)).toBe(true);
    expect(isProtectedOrUnder({ birth_date_ad: '2010-12-25' }, 16, now)).toBe(false);
    expect(isProtectedOrUnder({ birth_date_ad: '2010-12-26' }, 16, now)).toBe(true);
    expect(isProtectedOrUnder({ birth_year_bs: 2067 }, 16, now)).toBe(true);
    expect(isProtectedOrUnder({ birth_year_bs: 2060 }, 16, now)).toBe(false);
  });

  it('sends phone notices only for the question and its answer, never for the quiet family line or bookkeeping', () => {
    for (const action of ['RELATIVE_INVITE_TO_CONFIRM', 'RELATIVE_INVITE_CONFIRMED', 'RELATIVE_INVITE_DECLINED']) expect(notificationCategoryEnabled(action, {})).toBe(true);
    for (const action of ['RELATIVE_JOINED', 'RELATIVE_INVITE_ISSUED', 'RELATIVE_INVITE_CANCELLED', 'RELATIVE_INVITE_UNDONE']) expect(notificationCategoryEnabled(action, {})).toBe(false);
  });
});
