import { PrivacyEngineService, ViewerContext } from '../src/modules/genealogy/privacy/privacy-engine.service';
import { LiveKinshipReadService, KINSHIP_NODE_CAP } from '../src/modules/genealogy/privacy/kinship-read';
import { FamilyCircle } from '../src/modules/genealogy/privacy/family-circles';
import { scopeExceeds } from '../src/modules/profile/minor-policy';
import { settingValue } from '../src/modules/application-settings/application-settings.catalog';
import { PersonDetailDto, Role } from '@kashyap/contracts';

// E3-7 / PRF-04 unit coverage. Fictional ids only.
const GITA = 'gita-id', ANIL = 'anil-id', BIKASH = 'bikash-id';
const engine = new PrivacyEngineService();
const detail = (privacy: Record<string, string>): PersonDetailDto => ({
  id: GITA, primaryNameNepali: 'गीता', primaryNameEnglish: 'Fictional Gita', gender: 'FEMALE', livingStatus: 'LIVING', generation: 3,
  birthYearBs: 2040, birthDateBs: '2040-01-05', birthDateAd: '1983-04-18', currentAddress: 'Fictional lane 7',
  occupation: 'Fictional baker', education: 'Fictional school', biography: 'Fictional biography', gotra: 'Kashyap',
  isClaimed: true, claimedByUserId: 'gita-user', isArchived: false, version: 1, names: [],
  privacy: { phoneVisibility: 'PRIVATE', addressVisibility: 'VERIFIED_COMMUNITY', dobVisibility: 'VERIFIED_COMMUNITY', profileVisibility: 'VERIFIED_COMMUNITY', ...privacy },
  parents: [], spouses: [], children: [],
} as unknown as PersonDetailDto);
const member = (extra: Partial<ViewerContext> = {}): ViewerContext => ({ userId: 'u', personId: ANIL, roles: [Role.VERIFIED_MEMBER], isVerifiedMember: true, ...extra });
const inCircle = (circle: FamilyCircle, immediate = false): Partial<ViewerContext> => ({ circles: { seen: new Map([[GITA, circle]]), immediate: new Set(immediate ? [GITA] : []) } });
const wire = (d: PersonDetailDto) => JSON.parse(JSON.stringify(d));

describe('PrivacyEngineService and the family circles', () => {
  it.each(['RELATIVES', 'VERIFIED_COMMUNITY'])('shows a detail kept to %s to close family and relatives, and omits it for a member outside (key absent, not null)', (level) => {
    const d = detail({ profileVisibility: level, addressVisibility: level, dobVisibility: level });
    for (const circle of ['CLOSE', 'RELATIVES'] as const) {
      const near = engine.filterPersonDetail(d, member(inCircle(circle)));
      expect([near.occupation, near.currentAddress, near.birthDateAd]).toEqual(['Fictional baker', 'Fictional lane 7', '1983-04-18']);
    }
    const far = wire(engine.filterPersonDetail(d, member({ personId: BIKASH })));
    for (const key of ['occupation', 'education', 'biography', 'avatarUrl', 'currentAddress', 'birthDateAd']) expect(far).not.toHaveProperty(key);
  });
  it('covers someone who has passed away as well', () => {
    const dead = engine.filterPersonDetail({ ...detail({ profileVisibility: 'RELATIVES' }), livingStatus: 'DECEASED' } as PersonDetailDto, member());
    expect(dead.occupation).toBeUndefined();
  });
  it('gives only name and generation on the family line', () => {
    const line = wire(engine.filterPersonDetail(detail({}), member(inCircle('LINE'))));
    expect(line).toEqual({
      id: GITA, primaryNameNepali: 'गीता', primaryNameEnglish: 'Fictional Gita', generation: 3, nameOnly: true, names: [],
      gender: 'UNKNOWN', livingStatus: 'UNKNOWN', branchId: '', branchName: '', isClaimed: false, gotra: '',
      privacy: { phoneVisibility: 'PRIVATE', addressVisibility: 'PRIVATE', dobVisibility: 'PRIVATE' }, parents: [], spouses: [], children: [], siblings: [],
    });
  });
  it('hides the birth year from relatives when the date of birth is kept closer, not from close family', () => {
    const d = detail({ dobVisibility: 'IMMEDIATE_FAMILY' });
    expect(wire(engine.filterPersonDetail(d, member(inCircle('RELATIVES'))))).not.toHaveProperty('birthYearBs');
    expect(wire(engine.filterPersonDetail(d, member(inCircle('RELATIVES'))))).not.toHaveProperty('birthDateBs');
    expect(engine.filterPersonDetail(d, member(inCircle('CLOSE'))).birthYearBs).toBe(2040);
    expect(engine.filterPersonDetail(d, member(inCircle('CLOSE'))).birthDateAd).toBeUndefined();
    expect(engine.filterPersonDetail(d, member(inCircle('CLOSE', true))).birthDateAd).toBe('1983-04-18');
  });
  it('lets the person and administrators through', () => {
    const d = detail({ profileVisibility: 'RELATIVES' });
    expect(engine.filterPersonDetail(d, member({ userId: 'gita-user', personId: GITA })).occupation).toBeDefined();
    expect(engine.filterPersonDetail(d, { userId: 'a', roles: [Role.SUPER_ADMIN] }).occupation).toBeDefined();
  });
  it('shows a record only through the circles, or when it is open to everyone', () => {
    const sees = (visibility: string, viewer?: ViewerContext) => engine.isRecordVisible({ id: GITA, profile_visibility: visibility as never, is_archived: false }, viewer);
    for (const v of ['PRIVATE', 'IMMEDIATE_FAMILY', 'RELATIVES', 'VERIFIED_COMMUNITY']) expect(sees(v, member())).toBe(false);
    expect(sees('VERIFIED_COMMUNITY', member(inCircle('RELATIVES')))).toBe(true);
    expect(sees('VERIFIED_COMMUNITY', { ...member(inCircle('RELATIVES')), personId: undefined })).toBe(false);
    expect(sees('PUBLIC', member())).toBe(true);
    expect(engine.isRecordVisible({ id: GITA, profile_visibility: 'PUBLIC' as never, birth_date_ad: '2020-01-01' }, member())).toBe(false);
  });
});

describe('RELATIVES ordering and validation lists', () => {
  it('slots between IMMEDIATE_FAMILY and VERIFIED_COMMUNITY for the minor lock (E1-2)', () => {
    expect(scopeExceeds('RELATIVES', 'IMMEDIATE_FAMILY')).toBe(true);
    expect(scopeExceeds('RELATIVES', 'PRIVATE')).toBe(true);
    expect(scopeExceeds('IMMEDIATE_FAMILY', 'RELATIVES')).toBe(false);
    expect(scopeExceeds('VERIFIED_COMMUNITY', 'RELATIVES')).toBe(true);
    expect(scopeExceeds('RELATIVES', 'RELATIVES')).toBe(false);
  });
  it('accepts 1..5 for relatives, and 2..15 or no limit for the family line', () => {
    for (const ok of [1, 2, 5]) expect(settingValue('visibility.relatives_generations', ok)).toBe(ok);
    for (const bad of [0, 6, 1.5, '4', null]) expect(() => settingValue('visibility.relatives_generations', bad)).toThrow();
    for (const ok of [0, 2, 15]) expect(settingValue('visibility.family_line_generations', ok)).toBe(ok);
    for (const bad of [1, 16, -1, '4', null]) expect(() => settingValue('visibility.family_line_generations', bad)).toThrow();
  });
});

describe('KinshipReadPort live implementation', () => {
  const make = (rows: Array<{ id: string; depth: number }> = []) => {
    const query = jest.fn().mockResolvedValue({ rows });
    return { query, port: new LiveKinshipReadService({ query } as never) };
  };
  it('runs no query for an unlinked viewer and reports infinity', async () => {
    const { query, port } = make();
    expect((await port.distancesFrom(undefined, 4)).size).toBe(0);
    expect(await port.distance(undefined, GITA, 4)).toBeNull();
    expect(query).not.toHaveBeenCalled();
  });
  it('walks once, over verified links only, bounded by depth and node cap', async () => {
    const { query, port } = make([{ id: ANIL, depth: 0 }, { id: GITA, depth: 4 }]);
    const map = await port.distancesFrom(ANIL, 4);
    expect(map.get(GITA)).toBe(4);
    expect(query).toHaveBeenCalledTimes(1);
    const [sql, params] = query.mock.calls[0];
    expect(sql).toMatch(/WITH RECURSIVE/);
    expect(sql).toMatch(/confidence = 'VERIFIED'/);
    expect(sql).toMatch(/is_archived = FALSE/);
    expect(sql).toMatch(/w\.depth < \$2/);
    expect(params).toEqual([ANIL, 4, KINSHIP_NODE_CAP]);
    expect(await port.distance(ANIL, 'someone-else', 4)).toBeNull();
  });
});
