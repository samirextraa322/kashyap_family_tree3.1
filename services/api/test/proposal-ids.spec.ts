import { validateProposal } from '../src/modules/change-requests/proposal-validation';
import { isUuid } from '../src/common/validation/request-fields';

describe('person ids in a proposal', () => {
  const older = 'a0000003-0000-0000-0000-000000000302';

  it('accepts every id the database stores, including older records without version bits', () => {
    expect(isUuid(older)).toBe(true);
    expect(() => validateProposal('ADD_CHILD', older, { primaryNameEnglish: 'Test Child', gender: 'MALE' })).not.toThrow();
    expect(() => validateProposal('ADD_CHILD', older, { childPersonId: older })).not.toThrow();
  });

  it('still refuses anything that is not an id', () => {
    for (const bad of ['abc', `${older}0`, 'a0000003-0000-0000-0000-00000000030g', 5, {}]) {
      expect(isUuid(bad)).toBe(false);
      expect(() => validateProposal('ADD_CHILD', bad, { primaryNameEnglish: 'Test Child' })).toThrow('must be a person ID');
    }
  });
});
