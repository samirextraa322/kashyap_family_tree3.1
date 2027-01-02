import { LivingStatus, PrivacyVisibility, Role } from '@kashyap/contracts';
import { PrivacyEngineService, type ViewerContext } from '../src/modules/genealogy';
import { DatabaseService } from '../src/database/database.service';
import { reviewAnswerSummary } from '../src/common/names/review-answer';

describe('REPORTS-94 already answered names', () => {
  it.each(['YES','NO','ASK'] as const)('returns a visible reviewer and %s without an account id', async answer => {
    const query=jest.fn().mockResolvedValue({rows:[{id:'reviewer',person:{id:'person'},name:'Hari Test',name_en:'Hari Test',name_ne:'काल्पनिक हरि'}]});
    const summary=await reviewAnswerSummary({query} as unknown as DatabaseService,'viewer','reviewer',answer,undefined,async () => () => 'NAME');
    expect(summary).toEqual({answer,name:{en:'Hari Test',ne:'काल्पनिक हरि'}});
    expect(JSON.stringify(summary)).not.toContain('reviewer');
    expect(query.mock.calls[0][0]).toContain('n.id=ANY(h.accounts)');
    expect(query.mock.calls[0][0]).toContain('p.family_id IN');
  });
  it('omits a hidden or no longer visible name', async () => {
    const query=jest.fn().mockResolvedValue({rows:[]});
    expect(await reviewAnswerSummary({query} as unknown as DatabaseService,'viewer','hidden','NO')).toBeUndefined();
  });
  it.each([
    ['admin of another branch', false, false, false],
    ['relative', true, false, true],
    ['under-18 reviewer outside circles', false, true, false],
  ] as const)('F1 applies Person visibility: %s', async (_label, relative, minor, visible) => {
    const viewer: ViewerContext = {userId: 'viewer', personId: 'viewer-person', roles: [Role.BRANCH_ADMIN],
      branchIds: ['branch-a'], roleAssignments: [{role: Role.BRANCH_ADMIN, branchId: 'branch-a'}],
      circles: {seen: new Map(relative ? [['person', 'RELATIVES' as const]] : []), immediate: new Set()}};
    const query = jest.fn().mockResolvedValue({rows: [{id: 'reviewer', person: {
      id: 'person', branch_id: 'branch-b', claimed_user_id: 'reviewer',
      profile_visibility: minor ? PrivacyVisibility.PUBLIC : PrivacyVisibility.RELATIVES,
      living_status: LivingStatus.LIVING, is_minor_protected: false,
      birth_date_ad: minor ? '2015-01-01' : '1980-01-01',
    }, name: 'Fictional Hari', name_en: 'Fictional Hari', name_ne: null}]});
    const result = await reviewAnswerSummary({query} as unknown as DatabaseService, 'viewer', 'reviewer', 'YES',
      undefined, async () => person => new PrivacyEngineService().isRecordVisible(person, viewer) ? 'NAME' : false);
    expect(result).toEqual(visible ? {answer: 'YES', name: {en: 'Fictional Hari'}} : undefined);
  });
  it('does not guess an unknown answer or reviewer', async () => {
    const query=jest.fn();
    const visibility=jest.fn();
    expect(await reviewAnswerSummary({query} as unknown as DatabaseService,'viewer',null,'YES')).toBeUndefined();
    expect(await reviewAnswerSummary({query} as unknown as DatabaseService,'viewer','reviewer',undefined,undefined,visibility)).toBeUndefined();
    expect(query).not.toHaveBeenCalled();
    expect(visibility).not.toHaveBeenCalled();
  });
});
