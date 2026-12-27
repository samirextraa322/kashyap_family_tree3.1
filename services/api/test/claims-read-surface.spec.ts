import { readSurface } from './helpers/read-surface';
import type { TwoFamilies } from './helpers/two-families';

const UNKNOWN = '00000000-0000-4000-8000-0000000000ff';
const FAMILY = '00000000-0000-4000-8000-000000000001';
const WAITING = '00000000-0000-4000-8000-000000000002';
const PERSON = '00000000-0000-4000-8000-000000000003';

/** A new read must actually reach planted data in the database wall sweep, rather than fail validation. */
describe('SOLO-50 read surface', () => {
  const who = { personId: PERSON, userId: PERSON };
  const fixture = { A: { family: FAMILY, father: PERSON, grandfather: PERSON, branch: FAMILY,
    asha: who, bina: who, open: who, ids: { ZalUnplaced: WAITING } } } as unknown as TwoFamilies;
  const surface = readSurface(() => fixture, UNKNOWN);

  it('asks the alone-decision list for family A rather than omitting the required family', () => {
    expect(surface.queries('/claims/alone-decisions')).toBe(`familyId=${FAMILY}`);
  });

  it('asks the placement preview about the planted waiting member and target', () => {
    expect(surface.targets('/distant-join/unplaced/:id/alone')).toEqual([[WAITING]]);
    expect(surface.queries('/distant-join/unplaced/:id/alone')).toBe(`personId=${PERSON}`);
    expect(surface.targets('/distant-join/families/:familyId/unplaced')).toEqual([[FAMILY]]);
  });
});
