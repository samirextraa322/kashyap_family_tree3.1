import type { PoolClient } from 'pg';
import { lockContentActor } from '../src/common/family/content-actor';
import { contentSourceColumnsSql, contentSourceValueSql, runFamilyRequest, selectedContentFamilySql, setRequestPlace } from '../src/common/family/request-place';

const family='10000000-0000-4000-8000-000000000001';
const account='20000000-0000-4000-8000-000000000001';
const person='30000000-0000-4000-8000-000000000001';
const scoped=<T>(work:()=>Promise<T>)=>runFamilyRequest(()=>{
  setRequestPlace({familyId:family,accountId:account,personId:person,membershipVersion:2,roleAssignments:[]});return work();
});
describe('T03/T07 content transaction authority',()=>{
  it('T15: missing disabled scope changes neither SQL nor database calls',async()=>{
    const query=jest.fn();
    await runFamilyRequest(async()=>{
      expect(selectedContentFamilySql('p.family_id')).toBe('');
      expect(contentSourceColumnsSql()).toBe('');expect(contentSourceValueSql('$1')).toBe('');
      await lockContentActor({query} as unknown as PoolClient);
    });
    expect(query).not.toHaveBeenCalled();
  });
  it('T03/T07: revoked or changed membership cannot use authority from authentication',async()=>{
    const query=jest.fn().mockResolvedValue({rows:[]});
    await scoped(()=>expect(lockContentActor({query} as unknown as PoolClient)).rejects.toThrow('Content unavailable'));
    query.mockResolvedValue({rows:[{version:3,person_id:person,role:'MEMBER',assignments:[]}]});
    await scoped(()=>expect(lockContentActor({query} as unknown as PoolClient)).rejects.toThrow('Content unavailable'));
    query.mockResolvedValue({rows:[{version:2,person_id:person,role:'MEMBER',assignments:[{role:'BRANCH_ADMIN',branchId:family}]}]});
    await scoped(()=>expect(lockContentActor({query} as unknown as PoolClient)).rejects.toThrow('Content unavailable'));
  });
  it('T03/T07: unchanged local membership locks and accepts only its own role snapshot',async()=>{
    const query=jest.fn().mockResolvedValue({rows:[{version:2,person_id:person,role:'MEMBER',assignments:[]}]});
    await scoped(async()=>{
      await lockContentActor({query} as unknown as PoolClient);
      expect(query.mock.calls[0][1]).toEqual([account,family]);
      expect(query.mock.calls[0][0]).toContain('FOR SHARE OF r');
      expect(contentSourceValueSql('$1')).toContain(family);
    });
  });
});
