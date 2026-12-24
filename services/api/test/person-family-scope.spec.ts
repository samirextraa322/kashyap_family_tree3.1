import { familyScopeCondition } from '../src/database/repositories/person-family-scope';

describe('Name search with a family code', () => {
  it('asks for a day that exists, on 29 February too', () => {
    // 2028-02-29 at noon in Nepal. 2010 has no 29 February, and PostgreSQL refuses a day that does not exist.
    const params: unknown[] = [];
    familyScopeCondition([], 'Maya', params, new Date('2028-02-29T06:15:00Z'));
    expect(params).toContain('2010-02-28');
    expect(params).not.toContain('2010-02-29');
  });
});
