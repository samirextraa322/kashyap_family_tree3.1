import { LivingStatus, PrivacyVisibility, Role } from '@kashyap/contracts';
import { PrivacyEngineService } from '../src/modules/genealogy';
import {
  PROXY_TARGET_CAP,
  activeAccountExistsSql,
  canProxyForInviteeSql,
  checkProxyAllowed,
  loadProxyTargetsForEvents,
  notDeceasedSql,
  pickDualNames,
  proxyRelationshipSql,
  type ProxyCandidateRow,
  type ProxyQueryExecutor,
} from '../src/modules/calendar/calendar-proxy';

describe('calendar-proxy shared helpers (ANSWER-FOR)', () => {
  it('reuses one relationship SQL rule across checkProxyAllowed and canProxyForInviteeSql', () => {
    const rel = proxyRelationshipSql('p.id', 'u.person_id');
    expect(rel).toContain("parent_links");
    expect(rel).toContain("confidence='VERIFIED'");
    expect(rel).toContain("spouse_links");
    expect(rel).toContain("status='CURRENT'");
    const rule = canProxyForInviteeSql({
      eventAlias: 'e',
      actorIdParam: 'u.id',
      actorPersonParam: 'u.person_id',
      personExpr: 'p.id',
    });
    expect(rule).toContain('e.host_user_id=u.id');
    expect(rule).toContain(rel);
    expect(activeAccountExistsSql('p')).toContain('p.claimed_user_id=ua.id');
    expect(notDeceasedSql('p')).toContain("p.living_status<>'DECEASED'");
    expect(notDeceasedSql('p')).toContain('p.death_date_ad IS NULL');
  });

  it('checkProxyAllowed enforces host, no-person, self, and linked outcomes', async () => {
    const query = jest.fn().mockResolvedValue({ rows: [] });
    expect(
      await checkProxyAllowed(
        { query } as never,
        { eventHostUserId: 'host', actorUserId: 'host', actorPersonId: null, inviteePersonId: 'p1' },
      ),
    ).toBe('ALLOWED');
    expect(query).not.toHaveBeenCalled();

    expect(
      await checkProxyAllowed(
        { query } as never,
        { eventHostUserId: 'host', actorUserId: 'u1', actorPersonId: null, inviteePersonId: 'p1' },
      ),
    ).toBe('NO_PERSON');

    expect(
      await checkProxyAllowed(
        { query } as never,
        { eventHostUserId: 'host', actorUserId: 'u1', actorPersonId: 'p1', inviteePersonId: 'p1' },
      ),
    ).toBe('SELF');

    expect(
      await checkProxyAllowed(
        { query } as never,
        { eventHostUserId: 'host', actorUserId: 'u1', actorPersonId: 'p1', inviteePersonId: 'p2' },
      ),
    ).toBe('NOT_LINKED');
    expect(query).toHaveBeenCalledTimes(1);

    query.mockResolvedValueOnce({ rows: [{ '?column?': 1 }] });
    expect(
      await checkProxyAllowed(
        { query } as never,
        { eventHostUserId: 'host', actorUserId: 'u1', actorPersonId: 'p1', inviteePersonId: 'p2' },
      ),
    ).toBe('ALLOWED');
  });

  it('pickDualNames preserves both languages and falls back to Member', () => {
    expect(
      pickDualNames(
        [
          { person_id: 'p1', language: 'en', full_name: 'Fictional Laxmi' },
          { person_id: 'p1', language: 'ne', full_name: 'काल्पनिक लक्ष्मी' },
        ],
        'p1',
      ),
    ).toEqual({
      displayName: 'Fictional Laxmi',
      displayNameNepali: 'काल्पनिक लक्ष्मी',
      displayNameEnglish: 'Fictional Laxmi',
    });

    expect(pickDualNames([], 'missing')).toEqual({
      displayName: 'Member',
      displayNameNepali: null,
      displayNameEnglish: null,
    });
  });

  it('caps inline answerFor at 50, prioritizes close relatives, masks hidden proxy actor, and omits invisible people', async () => {
    const privacy = new PrivacyEngineService();
    const visibleIds = new Set<string>();
    const candidates: ProxyCandidateRow[] = [];

    for (let i = 0; i < 55; i++) {
      const id = `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`;
      visibleIds.add(id);
      candidates.push({
        eventId: 'e1',
        id,
        branch_id: 'b1',
        living_status: LivingStatus.LIVING,
        birth_date_ad: null,
        birth_date_bs: null,
        birth_year_bs: 1980,
        is_minor_protected: false,
        is_archived: false,
        profile_visibility: PrivacyVisibility.VERIFIED_COMMUNITY,
        claimed_user_id: null,
        response: i === 54 ? 'GOING' : 'INVITED',
        proxyBy: i === 54 ? 'u-hidden-actor' : null,
        proxyByPersonId: i === 54 ? 'p-hidden-actor' : null,
        pp_id: i === 54 ? 'p-hidden-actor' : null,
        pp_branch_id: i === 54 ? 'b2' : null,
        pp_living_status: i === 54 ? LivingStatus.LIVING : null,
        pp_birth_date_ad: null,
        pp_birth_date_bs: null,
        pp_birth_year_bs: i === 54 ? 1990 : null,
        pp_is_minor_protected: false,
        pp_is_archived: false,
        pp_profile_visibility: i === 54 ? PrivacyVisibility.PRIVATE : null,
        pp_claimed_user_id: i === 54 ? 'u-hidden-actor' : null,
        isCloseRelative: i === 54,
      });
    }

    // Add one invisible relative who must be omitted from answerFor and total.
    candidates.push({
      eventId: 'e1',
      id: '00000000-0000-4000-8000-999999999999',
      branch_id: 'b2',
      living_status: LivingStatus.LIVING,
      birth_date_ad: null,
      birth_date_bs: null,
      birth_year_bs: 1975,
      is_minor_protected: false,
      is_archived: false,
      profile_visibility: PrivacyVisibility.PRIVATE,
      claimed_user_id: null,
      response: 'INVITED',
      proxyBy: null,
      proxyByPersonId: null,
      pp_id: null,
      pp_branch_id: null,
      pp_living_status: null,
      pp_birth_date_ad: null,
      pp_birth_date_bs: null,
      pp_birth_year_bs: null,
      pp_is_minor_protected: null,
      pp_is_archived: null,
      pp_profile_visibility: null,
      pp_claimed_user_id: null,
      isCloseRelative: true,
    });

    const query = jest.fn().mockImplementation(async (sql: string) => {
      if (sql.includes('FROM calendar_events e')) return { rows: candidates };
      if (sql.includes('FROM user_accounts u')) {
        return {
          rows: [
            {
              person_id: 'actor-p',
              roles: [Role.VERIFIED_MEMBER],
              assignments: [{ role: Role.VERIFIED_MEMBER, branchId: 'b1' }],
            },
          ],
        };
      }
      if (sql.includes('FROM person_names')) {
        return {
          rows: [
            { person_id: '00000000-0000-4000-8000-000000000054', language: 'en', full_name: 'Close Laxmi' },
            { person_id: '00000000-0000-4000-8000-000000000054', language: 'ne', full_name: 'नजिककी लक्ष्मी' },
            { person_id: 'p-hidden-actor', language: 'en', full_name: 'Secret Actor' },
          ],
        };
      }
      return { rows: [] };
    });

    const circles = {
      withCircles: async (viewer: Record<string, unknown>) => ({
        ...viewer,
        circles: {
          seen: new Map([...visibleIds].map((id) => [id, 'RELATIVES' as const])),
          immediate: new Set(['00000000-0000-4000-8000-000000000054']),
        },
      }),
    };

    const result = await loadProxyTargetsForEvents({
      executor: { query } as unknown as ProxyQueryExecutor,
      events: [{ id: 'e1', lifecycle_state: 'ACTIVE', recurrence_rule_id: null }],
      userId: 'actor-u',
      privacy,
      circles: circles as never,
    });

    const summary = result.answerForByEvent.get('e1')!;
    expect(summary.total).toBe(55);
    expect(summary.items).toHaveLength(PROXY_TARGET_CAP);
    expect(summary.items[0]).toMatchObject({
      personId: '00000000-0000-4000-8000-000000000054',
      displayName: 'Close Laxmi',
      displayNameNepali: 'नजिककी लक्ष्मी',
      displayNameEnglish: 'Close Laxmi',
      photoVersion: null,
      response: 'GOING',
      proxyBy: 'u-hidden-actor',
      proxyByName: null,
      answeredByMe: false,
      isCloseRelative: true,
    });
    expect(JSON.stringify(summary.items)).not.toContain('Secret Actor');
    expect(JSON.stringify(summary.items)).not.toContain('999999999999');
  });

  it('skips viewer and name queries when there are no eligible candidates', async () => {
    const query = jest.fn().mockResolvedValue({ rows: [] });
    const withCircles = jest.fn();
    const result = await loadProxyTargetsForEvents({
      executor: { query } as unknown as ProxyQueryExecutor,
      events: [{ id: 'e1', lifecycle_state: 'ACTIVE', recurrence_rule_id: null }],
      userId: 'actor-u',
      privacy: new PrivacyEngineService(),
      circles: { withCircles } as never,
    });
    expect(result.answerForByEvent.size).toBe(0);
    expect(query).toHaveBeenCalledTimes(1);
    expect(withCircles).not.toHaveBeenCalled();
  });
});
