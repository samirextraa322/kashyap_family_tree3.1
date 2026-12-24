import { ErrorCode, Gender, LivingStatus, PrivacyVisibility, Role } from '@kashyap/contracts';
import { findKinshipPaths, findShortestPathsFromOrigin, PathEdge } from '../src/modules/genealogy/kinship-path';
import { KinshipPathService } from '../src/modules/genealogy/kinship-path.service';
import { PrivacyEngineService, ViewerContext } from '../src/modules/genealogy/privacy/privacy-engine.service';
import { buildCalendarEventRoster, detectPossibleDoubleCount } from '../src/modules/calendar/calendar-roster';
import { CalendarService } from '../src/modules/calendar/calendar.service';
import type { DatabaseService } from '../src/database/database.service';
import type { FamilyCirclesService } from '../src/modules/genealogy/privacy/family-circles.service';
import type { KinshipReadPort } from '../src/modules/genealogy/privacy/kinship-read';
import type { CalendarDeliveryService } from '../src/modules/calendar/calendar-delivery.service';
import type { CalendarAudienceService } from '../src/modules/calendar/calendar-audience.service';
import type { ApplicationSettingsService } from '../src/modules/application-settings/application-settings.service';

const link = (parent: string, child: string): PathEdge[] => [
  { a: parent, b: child, kind: 'child' },
  { a: child, b: parent, kind: 'parent' },
];
const wed = (x: string, y: string): PathEdge[] => [
  { a: x, b: y, kind: 'spouse' },
  { a: y, b: x, kind: 'spouse' },
];

const UUID = {
  me: '00000000-0000-4000-8000-000000000001',
  p1: '00000000-0000-4000-8000-000000000002',
  p2: '00000000-0000-4000-8000-000000000003',
  p3: '00000000-0000-4000-8000-000000000004',
  p4: '00000000-0000-4000-8000-000000000005',
  hidden1: '00000000-0000-4000-8000-000000000006',
  hidden2: '00000000-0000-4000-8000-000000000007',
  target1: '00000000-0000-4000-8000-000000000008',
  target2: '00000000-0000-4000-8000-000000000009',
  secret: '00000000-0000-4000-8000-000000000010',
  far: '00000000-0000-4000-8000-000000000011',
  branchA: '10000000-0000-4000-8000-000000000001',
  userMe: '20000000-0000-4000-8000-000000000001',
  userOther: '20000000-0000-4000-8000-000000000002',
};

describe('RELATED #1: batch kinship relation summaries', () => {
  it('matches findKinshipPaths canonical ordering in a single pass', () => {
    const edges = [
      ...link('gp', 'p'),
      ...link('p', 'me'),
      ...link('p', 'sib'),
      ...wed('me', 'sp'),
      ...link('sp_p', 'sp'),
      ...link('sp_p', 'sp_sib'),
      ...wed('me', 'tie_s'),
      ...wed('tie_s', 'tie'),
      ...link('tie_m', 'me'),
      ...link('tie_m', 'tie'),
      ...link('tie_n', 'me'),
      ...link('tie_n', 'tie'),
    ];
    const targets = ['me', 'gp', 'sib', 'sp', 'sp_sib', 'tie', 'missing'];
    const batch = findShortestPathsFromOrigin(edges, 'me', targets, { maxDepth: 6 });

    expect(batch.has('missing')).toBe(false);
    for (const t of targets.filter((x) => x !== 'missing')) {
      const single = findKinshipPaths(edges, 'me', t, { maxDepth: 6 })!.canonical;
      expect(batch.get(t)).toEqual(single);
    }
  });

  it('honours maxDepth', () => {
    const chain = ['n0', 'n1', 'n2', 'n3', 'n4', 'n5', 'n6', 'n7'];
    const edges = chain.slice(1).flatMap((c, i) => link(chain[i], c));
    const batch = findShortestPathsFromOrigin(edges, 'n0', ['n6', 'n7'], { maxDepth: 6 });
    expect(batch.get('n6')?.steps).toHaveLength(6);
    expect(batch.has('n7')).toBe(false);
  });

  it('omits hidden targets, hides intermediate count, and uses one batch query set', async () => {
    const edges: PathEdge[] = [
      ...link(UUID.p1, UUID.me),
      ...link(UUID.p2, UUID.p1),
      ...link(UUID.hidden1, UUID.me),
      ...link(UUID.target1, UUID.hidden1),
      ...wed(UUID.hidden1, UUID.hidden2),
      ...link(UUID.target2, UUID.hidden2),
      ...link(UUID.secret, UUID.me),
    ];
    const personRow = (id: string, visibility: PrivacyVisibility) => ({
      id,
      branch_id: UUID.branchA,
      is_archived: false,
      profile_visibility: visibility,
      claimed_user_id: null,
      living_status: LivingStatus.LIVING,
      is_minor_protected: false,
      birth_year_bs: 2040,
      birth_date_bs: null,
      birth_date_ad: '1983-06-01',
    });
    const allPersons = [
      personRow(UUID.me, PrivacyVisibility.PUBLIC),
      personRow(UUID.p1, PrivacyVisibility.PUBLIC),
      personRow(UUID.p2, PrivacyVisibility.PUBLIC),
      personRow(UUID.hidden1, PrivacyVisibility.PRIVATE),
      personRow(UUID.hidden2, PrivacyVisibility.PRIVATE),
      personRow(UUID.target1, PrivacyVisibility.PUBLIC),
      personRow(UUID.target2, PrivacyVisibility.PUBLIC),
      personRow(UUID.secret, PrivacyVisibility.PRIVATE),
    ];

    const query = jest.fn(async (sql: string) => {
      if (sql.includes('FROM edges')) return { rows: edges };
      if (sql.includes('FROM persons')) return { rows: allPersons };
      throw new Error(`Unexpected query: ${sql}`);
    });
    const distancesFrom = jest.fn(
      async () =>
        new Map<string, number>([
          [UUID.me, 0],
          [UUID.p1, 1],
          [UUID.p2, 2],
          [UUID.hidden1, 1],
          [UUID.target1, 2],
          [UUID.hidden2, 2],
          [UUID.target2, 3],
          [UUID.secret, 1],
        ]),
    );
    const circles = { withCircles: jest.fn(async (v?: ViewerContext) => v) } as unknown as FamilyCirclesService;
    const service = new KinshipPathService(
      { query } as unknown as DatabaseService,
      { distancesFrom } as unknown as KinshipReadPort,
      new PrivacyEngineService(),
      circles,
    );

    const viewer: ViewerContext = {
      userId: UUID.userMe,
      personId: UUID.me,
      roles: [Role.VERIFIED_MEMBER],
      isVerifiedMember: true,
    };

    const res = await service.getRelationSummaries(
      [UUID.me, UUID.p2, UUID.target1, UUID.target2, UUID.secret, UUID.far],
      viewer,
    );

    expect(res.relations[UUID.me]).toEqual({ kind: 'self' });
    expect(res.relations[UUID.p2]).toEqual({ kind: 'steps', steps: ['parent', 'parent'] });
    // One hidden node and two hidden nodes produce the exact same payload with no count or steps.
    expect(res.relations[UUID.target1]).toEqual({ kind: 'relative' });
    expect(res.relations[UUID.target2]).toEqual({ kind: 'relative' });
    // Hidden target and unreachable target are absent completely.
    expect(UUID.secret in res.relations).toBe(false);
    expect(UUID.far in res.relations).toBe(false);
    // One distancesFrom call, one edge query, one persons query for the entire batch.
    expect(distancesFrom).toHaveBeenCalledTimes(1);
    expect(distancesFrom).toHaveBeenCalledWith(UUID.me, 6);
    expect(query).toHaveBeenCalledTimes(2);
  });

  it('returns empty relations for unlinked viewer', async () => {
    const query = jest.fn();
    const distancesFrom = jest.fn();
    const circles = { withCircles: jest.fn(async (v?: ViewerContext) => v) } as unknown as FamilyCirclesService;
    const service = new KinshipPathService(
      { query } as unknown as DatabaseService,
      { distancesFrom } as unknown as KinshipReadPort,
      new PrivacyEngineService(),
      circles,
    );
    const res = await service.getRelationSummaries([UUID.p1], {
      userId: UUID.userMe,
      roles: [Role.REGISTERED_USER],
    });
    expect(res).toEqual({ relations: {} });
    expect(distancesFrom).not.toHaveBeenCalled();
    expect(query).not.toHaveBeenCalled();
  });
});

describe('RELATED #2: contactPhone privacy rules', () => {
  const engine = new PrivacyEngineService();
  const baseDetail = (overrides: Record<string, unknown> = {}) => ({
    id: UUID.p1,
    primaryNameNepali: 'राम काल्पनिक',
    primaryNameEnglish: 'Ram Fictional',
    gender: Gender.MALE,
    livingStatus: LivingStatus.LIVING,
    generation: 3,
    branchId: UUID.branchA,
    branchName: 'काल्पनिक शाखा',
    birthYearBs: 2040,
    birthDateAd: '1983-06-01',
    isClaimed: true,
    claimedByUserId: UUID.userOther,
    isArchived: false,
    isMinorProtected: false,
    contactPhone: '+9779800000001',
    names: [],
    parents: [],
    spouses: [],
    children: [],
    privacy: {
      phoneVisibility: PrivacyVisibility.VERIFIED_COMMUNITY,
      addressVisibility: PrivacyVisibility.PRIVATE,
      dobVisibility: PrivacyVisibility.PRIVATE,
      profileVisibility: PrivacyVisibility.PUBLIC,
    },
    ...overrides,
  });

  const viewerWith = (
    overrides: Partial<ViewerContext> = {},
    circle?: 'CLOSE' | 'RELATIVES' | 'LINE',
    immediate = false,
  ): ViewerContext => ({
    userId: UUID.userMe,
    personId: UUID.me,
    roles: [Role.VERIFIED_MEMBER],
    isVerifiedMember: true,
    circles: {
      seen: new Map(circle ? [[UUID.p1, circle]] : []),
      immediate: new Set(immediate ? [UUID.p1] : []),
    },
    ...overrides,
  });

  it('omits contactPhone key when signed out, deceased, minor, archived, or nameOnly', () => {
    const publicDetail = baseDetail({
      privacy: {
        phoneVisibility: PrivacyVisibility.PUBLIC,
        addressVisibility: PrivacyVisibility.PUBLIC,
        dobVisibility: PrivacyVisibility.PUBLIC,
        profileVisibility: PrivacyVisibility.PUBLIC,
      },
    });
    expect('contactPhone' in engine.filterPersonDetail(publicDetail, undefined)).toBe(false);
    expect('contactPhone' in engine.filterPersonDetail({ ...publicDetail, livingStatus: LivingStatus.DECEASED }, viewerWith({}, 'CLOSE', true))).toBe(false);
    expect('contactPhone' in engine.filterPersonDetail({ ...publicDetail, isMinorProtected: true }, viewerWith({ roles: [Role.SUPER_ADMIN] }, 'CLOSE', true))).toBe(false);
    expect('contactPhone' in engine.filterPersonDetail({ ...publicDetail, isArchived: true }, viewerWith({ roles: [Role.SUPER_ADMIN] }, 'CLOSE', true))).toBe(false);
    expect('contactPhone' in engine.filterPersonDetail(publicDetail, viewerWith({}, 'LINE'))).toBe(false);
  });

  it('omits contactPhone for PRIVATE even for admins and immediate family', () => {
    const privateDetail = baseDetail({
      privacy: {
        phoneVisibility: PrivacyVisibility.PRIVATE,
        addressVisibility: PrivacyVisibility.PRIVATE,
        dobVisibility: PrivacyVisibility.PRIVATE,
      },
    });
    expect('contactPhone' in engine.filterPersonDetail(privateDetail, viewerWith({ roles: [Role.SUPER_ADMIN] }, 'CLOSE', true))).toBe(false);
    // Stricter account setting also wins over wider person setting.
    expect('contactPhone' in engine.filterPersonDetail(
      baseDetail({ privacy: { phoneVisibility: PrivacyVisibility.PUBLIC, addressVisibility: PrivacyVisibility.PRIVATE, dobVisibility: PrivacyVisibility.PRIVATE } }),
      viewerWith({}, 'CLOSE', true),
      { accountContactVisibility: PrivacyVisibility.PRIVATE },
    )).toBe(false);
  });

  it('never shows a number on the close-family default, which nobody chose and the app calls "Only me"', () => {
    const immDetail = baseDetail({
      privacy: {
        phoneVisibility: PrivacyVisibility.IMMEDIATE_FAMILY,
        addressVisibility: PrivacyVisibility.PRIVATE,
        dobVisibility: PrivacyVisibility.PRIVATE,
      },
    });
    expect('contactPhone' in engine.filterPersonDetail(immDetail, viewerWith({ roles: [Role.SUPER_ADMIN] }, 'RELATIVES', false))).toBe(false);
    expect('contactPhone' in engine.filterPersonDetail(immDetail, viewerWith({}, 'RELATIVES', false))).toBe(false);
    expect('contactPhone' in engine.filterPersonDetail(immDetail, viewerWith({}, 'CLOSE', true))).toBe(false);
    expect('contactPhone' in engine.filterPersonDetail(immDetail, viewerWith({}, 'CLOSE', true), { accountContactVisibility: 'PUBLIC' })).toBe(false);
  });

  it('allows the choice "My relatives" for near relatives and PUBLIC for verified members only', () => {
    expect('contactPhone' in engine.filterPersonDetail(baseDetail(), viewerWith({}, undefined, false))).toBe(false);
    expect(engine.filterPersonDetail(baseDetail(), viewerWith({}, 'RELATIVES', false)).contactPhone).toBe('+9779800000001');

    const publicDetail = baseDetail({
      privacy: {
        phoneVisibility: PrivacyVisibility.PUBLIC,
        addressVisibility: PrivacyVisibility.PRIVATE,
        dobVisibility: PrivacyVisibility.PRIVATE,
      },
    });
    expect('contactPhone' in engine.filterPersonDetail(publicDetail, viewerWith({ isVerifiedMember: false, roles: [Role.REGISTERED_USER] }))).toBe(false);
    expect(engine.filterPersonDetail(publicDetail, viewerWith({ isVerifiedMember: true })).contactPhone).toBe('+9779800000001');
  });

  it('omits contactPhone when living adult has uncertain age (missing birth date)', () => {
    const uncertain = baseDetail({ birthYearBs: undefined, birthDateAd: undefined });
    expect('contactPhone' in engine.filterPersonDetail(uncertain, viewerWith({}, 'CLOSE', true))).toBe(false);
  });
});

describe('RELATED #3: event household headcount rules', () => {
  it('omits party count fields when askPartySize is off and no rows have a count', () => {
    const roster = buildCalendarEventRoster('ev-1', [
      { invitationId: 'i1', personId: 'p1', userId: 'u1', displayName: 'Asha Fictional', response: 'GOING', hasApp: true, proxyBy: null, proxyByName: null, respondedAt: null, partySize: null },
    ]);
    expect('askPartySize' in roster).toBe(false);
    expect('peopleComing' in roster.counts).toBe(false);
    expect('partySize' in roster.people[0]).toBe(false);
  });

  it('sums only valid Going replies and shows per-row numbers', () => {
    const roster = buildCalendarEventRoster(
      'ev-1',
      [
        { invitationId: 'i1', personId: 'p1', userId: 'u1', displayName: 'Asha Fictional', response: 'GOING', hasApp: true, proxyBy: null, proxyByName: null, respondedAt: null, partySize: 4 },
        { invitationId: 'i2', personId: 'p2', userId: 'u2', displayName: 'Bina Fictional', response: 'GOING', hasApp: true, proxyBy: null, proxyByName: null, respondedAt: null, partySize: null },
        { invitationId: 'i3', personId: 'p3', userId: null, displayName: 'Chitra Fictional', response: 'GOING', hasApp: false, proxyBy: 'u1', proxyByName: 'Asha Fictional', respondedAt: null, partySize: 3 },
        { invitationId: 'i4', personId: 'p4', userId: 'u4', displayName: 'Dev Fictional', response: 'DECLINED', hasApp: true, proxyBy: null, proxyByName: null, respondedAt: null, partySize: 5 },
      ],
      { askPartySize: true, possibleDoubleCount: true },
    );
    expect(roster.askPartySize).toBe(true);
    expect(roster.counts.peopleComing).toBe(7);
    expect(roster.counts.partyReplies).toBe(2);
    expect(roster.counts.possibleDoubleCount).toBe(true);
    expect(roster.people.find((p) => p.personId === 'p1')?.partySize).toBe(4);
    expect(roster.people.find((p) => p.personId === 'p2')?.partySize).toBeNull();
    expect(roster.people.find((p) => p.personId === 'p4')?.partySize).toBeNull();
  });

  it('detects possible household double-counting accurately', () => {
    // Two spouses both answering 2 -> true
    expect(
      detectPossibleDoubleCount(
        [
          { personId: 'p1', userId: 'u1', proxyBy: null, response: 'GOING', partySize: 2 },
          { personId: 'p2', userId: 'u2', proxyBy: null, response: 'GOING', partySize: 2 },
        ],
        [['p1', 'p2']],
      ),
    ).toBe(true);

    // Two spouses each answering 1 -> false (neither > 1)
    expect(
      detectPossibleDoubleCount(
        [
          { personId: 'p1', userId: 'u1', proxyBy: null, response: 'GOING', partySize: 1 },
          { personId: 'p2', userId: 'u2', proxyBy: null, response: 'GOING', partySize: 1 },
        ],
        [['p1', 'p2']],
      ),
    ).toBe(false);

    // Unrelated guests answering 5 and 3 -> false
    expect(
      detectPossibleDoubleCount(
        [
          { personId: 'p1', userId: 'u1', proxyBy: null, response: 'GOING', partySize: 5 },
          { personId: 'p2', userId: 'u2', proxyBy: null, response: 'GOING', partySize: 3 },
        ],
        [],
      ),
    ).toBe(false);

    // Proxy answered for relative and both have counts (> 1) -> true
    expect(
      detectPossibleDoubleCount([
        { personId: 'p1', userId: 'u1', proxyBy: null, response: 'GOING', partySize: 3 },
        { personId: 'p2', userId: null, proxyBy: 'u1', response: 'GOING', partySize: 2 },
      ]),
    ).toBe(true);
  });

  it('rejects out-of-range partySize and partySize when askPartySize is disabled', async () => {
    const query = jest.fn(async (sql: string) => {
      if (sql.includes('SELECT * FROM calendar_events')) {
        return { rows: [{ id: UUID.p1, version: 1, lifecycle_state: 'ACTIVE', starts_at: null, ask_party_size: false }] };
      }
      if (sql.includes('can_view')) {
        return { rows: [{ id: UUID.userMe, person_id: UUID.me, can_view: true }] };
      }
      return { rows: [] };
    });
    const service = new CalendarService(
      { transaction: async <T>(fn: (c: { query: typeof query }) => Promise<T>) => fn({ query }) } as unknown as DatabaseService,
      {} as CalendarDeliveryService,
      {} as CalendarAudienceService,
      {} as ApplicationSettingsService,
    );

    await expect(service.rsvpEvent(UUID.p1, UUID.userMe, { response: 'GOING', partySize: 0 })).rejects.toThrow();
    await expect(service.rsvpEvent(UUID.p1, UUID.userMe, { response: 'GOING', partySize: 21 })).rejects.toThrow();
    await expect(service.rsvpEvent(UUID.p1, UUID.userMe, { response: 'GOING', partySize: 2.5 })).rejects.toThrow();
    await expect(service.rsvpEvent(UUID.p1, UUID.userMe, { response: 'GOING', partySize: 3 })).rejects.toThrow(
      'This event does not ask for a head count',
    );
    expect(ErrorCode.FORBIDDEN).toBeDefined();
  });
});
