import { DatabaseService } from '../src/database/database.service';
import { reviewAnswerSummary } from '../src/common/names/review-answer';

describe('REPORTS-94 already answered names', () => {
  it.each(['YES','NO','ASK'] as const)('returns a visible reviewer and %s without an account id', async answer => {
    const query=jest.fn().mockResolvedValue({rows:[{id:'reviewer',person:{id:'person'},name:'Hari Test',name_en:'Hari Test',name_ne:'काल्पनिक हरि'}]});
    const summary=await reviewAnswerSummary({query} as unknown as DatabaseService,'viewer','reviewer',answer);
    expect(summary).toEqual({answer,name:{en:'Hari Test',ne:'काल्पनिक हरि'}});
    expect(JSON.stringify(summary)).not.toContain('reviewer');
    expect(query.mock.calls[0][0]).toContain('n.id=ANY(h.accounts)');
    expect(query.mock.calls[0][0]).toContain('p.family_id IN');
  });
  it('omits a hidden or no longer visible name', async () => {
    const query=jest.fn().mockResolvedValue({rows:[]});
    expect(await reviewAnswerSummary({query} as unknown as DatabaseService,'viewer','hidden','NO')).toBeUndefined();
  });
  it('does not guess an unknown answer or reviewer', async () => {
    const query=jest.fn();
    expect(await reviewAnswerSummary({query} as unknown as DatabaseService,'viewer',null,'YES')).toBeUndefined();
    expect(await reviewAnswerSummary({query} as unknown as DatabaseService,'viewer','reviewer',undefined)).toBeUndefined();
    expect(query).not.toHaveBeenCalled();
  });
});
