import { NotFoundException } from '@nestjs/common';
import { LivingStatus, PrivacyVisibility, Role } from '@kashyap/contracts';
import { PersonPhotoRow, PersonPhotoService, photoVersionOf } from '../src/modules/genealogy/person-photo.service';
import { PrivacyEngineService, ViewerContext } from '../src/modules/genealogy/privacy/privacy-engine.service';

/**
 * Who may see a relative's photo. Fictional data only. The state of the photo itself (not ready, evidence,
 * removed, blocked, suspended) is filtered in SQL and proven by person-photo.integration.spec.ts.
 */
describe('PersonPhotoService permission', () => {
  const id = '11111111-1111-4111-8111-111111111111';
  const adult = (patch: Partial<PersonPhotoRow> = {}): PersonPhotoRow => ({
    id, branch_id: 'branch-a', living_status: LivingStatus.LIVING, birth_year_bs: 2040, birth_date_bs: null,
    birth_date_ad: null, is_minor_protected: false, is_archived: false, claimed_user_id: 'owner',
    profile_visibility: PrivacyVisibility.VERIFIED_COMMUNITY, address_visibility: PrivacyVisibility.PRIVATE,
    dob_visibility: PrivacyVisibility.PRIVATE, phone_visibility: PrivacyVisibility.PRIVATE,
    asset_id: 'asset-1', thumbnail_id: 'thumb-1', thumbnail_checksum: 'abc', ...patch,
  });
  const other = '22222222-2222-4222-8222-222222222222';
  const within = (circle: 'CLOSE' | 'RELATIVES' | 'LINE') => ({ seen: new Map([[id, circle]]), immediate: new Set<string>() });
  const outsider: ViewerContext = { userId: 'viewer', personId: 'viewer-person', roles: [Role.VERIFIED_MEMBER], isVerifiedMember: true };
  const member: ViewerContext = { ...outsider, circles: within('RELATIVES') };
  const stranger: ViewerContext = { userId: 'new', roles: [Role.REGISTERED_USER] };
  const family: ViewerContext = { ...outsider, circles: { ...within('CLOSE'), immediate: new Set([id]) } };
  const owner: ViewerContext = { userId: 'owner', personId: id, roles: [Role.REGISTERED_USER] };

  let rows: PersonPhotoRow[];
  const db = { query: jest.fn(async () => ({ rows })) };
  const storage = { read: jest.fn() };
  const service = new PersonPhotoService(db as any, new PrivacyEngineService(), storage as any);

  beforeEach(() => { rows = [adult()]; jest.clearAllMocks(); });

  it('lets a relative see the photo of a profile they may see', () => {
    expect(service.canSeePhoto(adult(), member)).toBe(true);
    expect(service.canSeePhoto(adult({ profile_visibility: PrivacyVisibility.IMMEDIATE_FAMILY }), family)).toBe(true);
    expect(service.canSeePhoto(adult(), owner)).toBe(true);
  });

  it('refuses a member outside the family circles, and one who knows only the name', () => {
    expect(service.canSeePhoto(adult(), outsider)).toBe(false);
    expect(service.canSeePhoto(adult(), { ...outsider, circles: within('LINE') })).toBe(false);
  });

  it('refuses a stranger and a signed-out caller', () => {
    expect(service.canSeePhoto(adult(), stranger)).toBe(false);
    expect(service.canSeePhoto(adult({ profile_visibility: PrivacyVisibility.PUBLIC }), undefined)).toBe(false);
  });

  it('refuses when the viewer only gets a limited view of the profile', () => {
    expect(service.canSeePhoto(adult({ profile_visibility: PrivacyVisibility.PRIVATE }), family)).toBe(false);
    expect(service.canSeePhoto(adult({ profile_visibility: PrivacyVisibility.IMMEDIATE_FAMILY }), member)).toBe(false);
    expect(service.canSeePhoto(adult({ profile_visibility: PrivacyVisibility.RELATIVES }), outsider)).toBe(false);
    expect(service.canSeePhoto(adult({ profile_visibility: PrivacyVisibility.RELATIVES }), member)).toBe(true);
  });

  it('keeps the minor protections and removed records', () => {
    expect(service.canSeePhoto(adult({ is_minor_protected: true }), family)).toBe(false);
    expect(service.canSeePhoto(adult({ birth_year_bs: null }), family)).toBe(false); // unknown age
    expect(service.canSeePhoto(adult({ is_archived: true }), { ...member, roles: [Role.SUPER_ADMIN] })).toBe(false);
  });

  it('answers 404 the same way for no row and for a refused row', async () => {
    rows = [];
    const none = await service.open(id, member).catch((error) => error);
    rows = [adult({ profile_visibility: PrivacyVisibility.PRIVATE })];
    const refused = await service.open(id, member).catch((error) => error);
    const badId = await service.open('not-a-uuid', member).catch((error) => error);
    for (const error of [none, refused, badId]) {
      expect(error).toBeInstanceOf(NotFoundException);
      expect(error.getResponse()).toEqual(none.getResponse());
    }
    expect(storage.read).not.toHaveBeenCalled();
  });

  it('resolves many people with one photo query and gives an opaque version', async () => {
    rows = [adult(), adult({ id: other, asset_id: 'asset-2', profile_visibility: PrivacyVisibility.PRIVATE })];
    const summaries: Array<{ id: string; photoVersion?: string }> = [{ id }, { id: other }, { id }];
    await service.addPhotoVersions(summaries, member);
    expect(db.query).toHaveBeenCalledTimes(1);
    expect(summaries[0].photoVersion).toBe(photoVersionOf(rows[0]));
    expect(summaries[0].photoVersion).toMatch(/^[0-9a-f]{16}$/);
    expect(summaries[1].photoVersion).toBeUndefined();
  });
});
