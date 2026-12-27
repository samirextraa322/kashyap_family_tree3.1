import { NotFoundException } from '@nestjs/common';
import {
  familyCodeJoinEnabled,
  assertFamilyCodeJoinEnabled,
  familyCodeTreeHideMinors,
  FAMILY_CODE_TREE_HIDE_MINORS,
} from '../src/platform/config/family-code-join';
import { capabilities } from '../src/modules/capabilities/capabilities';
import { HALF_APPROVED_ALLOWLIST, isHalfApprovedRouteAllowed } from '../src/modules/auth';
import { pushText } from '../src/modules/notifications/push-text';
import {
  cleanOptionalText,
  cleanRequiredName,
  fcJoinDirectKey,
  firstNameOf,
  parseNameLanguage,
  parseRelation,
} from '../src/modules/family-code-join/family-code-join.policy';

describe('family-code-join policy & safety units', () => {
  it('feature switch FAMILY_CODE_JOIN_ENABLED defaults to off and blocks routes with 404', () => {
    expect(familyCodeJoinEnabled({})).toBe(false);
    expect(familyCodeJoinEnabled({ FAMILY_CODE_JOIN_ENABLED: 'false' })).toBe(false);
    expect(familyCodeJoinEnabled({ FAMILY_CODE_JOIN_ENABLED: 'true' })).toBe(true);

    const prev = process.env.FAMILY_CODE_JOIN_ENABLED;
    delete process.env.FAMILY_CODE_JOIN_ENABLED;
    try {
      expect(() => assertFamilyCodeJoinEnabled()).toThrow(NotFoundException);
      expect(capabilities({}).familyCodeJoin).toBe(false);
      expect(capabilities({ FAMILY_CODE_JOIN_ENABLED: 'true' }).familyCodeJoin).toBe(true);
    } finally {
      if (prev === undefined) delete process.env.FAMILY_CODE_JOIN_ENABLED;
      else process.env.FAMILY_CODE_JOIN_ENABLED = prev;
    }
  });

  it('single hide-minors setting defaults to false and honors both values', () => {
    expect(FAMILY_CODE_TREE_HIDE_MINORS).toBe(false);
    expect(familyCodeTreeHideMinors({})).toBe(false);
    expect(familyCodeTreeHideMinors({ FAMILY_CODE_TREE_HIDE_MINORS: 'false' })).toBe(false);
    expect(familyCodeTreeHideMinors({ FAMILY_CODE_TREE_HIDE_MINORS: 'true' })).toBe(true);
  });

  it('validates allowed relations, names, languages, and optional text', () => {
    for (const rel of ['CHILD', 'PARENT', 'SIBLING', 'SPOUSE']) {
      expect(parseRelation(rel)).toBe(rel);
    }
    expect(() => parseRelation('COUSIN')).toThrow();
    expect(() => parseRelation('UNCLE')).toThrow();

    expect(cleanRequiredName('  Kiran   Gurung ')).toBe('Kiran Gurung');
    expect(() => cleanRequiredName('')).toThrow();
    expect(() => cleanRequiredName('12345')).toThrow();
    expect(cleanOptionalText('  ', 50)).toBeNull();
    expect(cleanOptionalText('Hello', 50)).toBe('Hello');
    expect(() => cleanOptionalText('a'.repeat(51), 50)).toThrow();

    expect(parseNameLanguage(undefined)).toBe('en');
    expect(parseNameLanguage('ne')).toBe('ne');
    expect(parseNameLanguage('en')).toBe('en');
    expect(() => parseNameLanguage('fr')).toThrow();
    expect(firstNameOf('Hari Bahadur Gurung')).toBe('Hari');
    expect(firstNameOf('  ')).toBeNull();
  });

  it('produces symmetric chat direct keys scoped to requestId', () => {
    const reqId = '11111111-1111-4111-8111-111111111111';
    const a = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    const b = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
    expect(fcJoinDirectKey(reqId, a, b)).toBe(fcJoinDirectKey(reqId, b, a));
    expect(fcJoinDirectKey(reqId, a, b)).toBe(`fcjoin:${reqId}:${a}:${b}`);
  });

  it('fail-closed allow-list permits only explicit Stage 0/1 & own-account routes', () => {
    expect(HALF_APPROVED_ALLOWLIST.length).toBeGreaterThan(10);
    // Allowed
    expect(isHalfApprovedRouteAllowed('POST', '/family-code-join/preview')).toBe(true);
    expect(isHalfApprovedRouteAllowed('GET', '/family-code-join/tree')).toBe(true);
    expect(isHalfApprovedRouteAllowed('GET', '/family-code-join/requests/11111111-1111-4111-8111-111111111111/feed')).toBe(true);
    expect(isHalfApprovedRouteAllowed('POST', '/family-code-join/requests/11111111-1111-4111-8111-111111111111/chat')).toBe(true);
    expect(isHalfApprovedRouteAllowed('GET', '/capabilities')).toBe(true);
    expect(isHalfApprovedRouteAllowed('GET', '/profile/export')).toBe(true);
    expect(isHalfApprovedRouteAllowed('GET', '/notifications')).toBe(true);

    // Denied (fail closed)
    expect(isHalfApprovedRouteAllowed('GET', '/family-code-join/admin/families/11111111-1111-4111-8111-111111111111/requests')).toBe(false);
    expect(isHalfApprovedRouteAllowed('POST', '/family-code-join/admin/requests/11111111-1111-4111-8111-111111111111/decide')).toBe(false);
    expect(isHalfApprovedRouteAllowed('GET', '/community/posts')).toBe(false);
    expect(isHalfApprovedRouteAllowed('POST', '/community/posts')).toBe(false);
    expect(isHalfApprovedRouteAllowed('POST', '/community/posts/11111111-1111-4111-8111-111111111111/comments')).toBe(false);
    expect(isHalfApprovedRouteAllowed('PUT', '/community/posts/11111111-1111-4111-8111-111111111111/like')).toBe(false);
    expect(isHalfApprovedRouteAllowed('GET', '/calendar/events')).toBe(false);
    expect(isHalfApprovedRouteAllowed('POST', '/calendar/events/11111111-1111-4111-8111-111111111111/rsvp')).toBe(false);
    expect(isHalfApprovedRouteAllowed('GET', '/calendar/events/11111111-1111-4111-8111-111111111111/roster')).toBe(false);
    expect(isHalfApprovedRouteAllowed('GET', '/chat/conversations')).toBe(false);
    expect(isHalfApprovedRouteAllowed('POST', '/chat/direct')).toBe(false);
    expect(isHalfApprovedRouteAllowed('GET', '/genealogy/search')).toBe(false);
    expect(isHalfApprovedRouteAllowed('POST', '/genealogy/family-codes')).toBe(false);
    expect(isHalfApprovedRouteAllowed('GET', '/families')).toBe(false);
    expect(isHalfApprovedRouteAllowed('GET', '/distant-join/unplaced/me')).toBe(false);
    expect(isHalfApprovedRouteAllowed('GET', '/some-future-route-written-next-year')).toBe(false);
    expect(isHalfApprovedRouteAllowed('DELETE', '/family-code-join/requests/11111111-1111-4111-8111-111111111111/feed')).toBe(false);
    expect(isHalfApprovedRouteAllowed('GET', '/family-code-join/requests/../admin/requests')).toBe(false);
    expect(isHalfApprovedRouteAllowed(undefined, '/capabilities')).toBe(false);
    expect(isHalfApprovedRouteAllowed('GET', undefined)).toBe(false);
  });

  it('push text for all family-code-join notices is neutral with no member names', () => {
    const actions = [
      'FAMILY_CODE_JOIN_UNDONE',
      'FAMILY_CODE_JOIN_WAITING',
      'FAMILY_CODE_JOIN_APPROVED',
      'FAMILY_CODE_JOIN_DECLINED',
      'FAMILY_CODE_JOIN_ENDED',
      'FAMILY_CODE_JOIN_CHAT_MESSAGE',
    ];
    for (const action of actions) {
      const en = pushText(action, 'en');
      const ne = pushText(action, 'ne');
      expect(en.title).toBe('Bansaj');
      expect(ne.title).toBe('वंशज');
      expect(en.body.length).toBeGreaterThan(5);
      expect(ne.body.length).toBeGreaterThan(5);
      expect(en.body).not.toContain('You have a new update');
      expect(en.body).not.toMatch(/\{|}/);
    }
  });
});
