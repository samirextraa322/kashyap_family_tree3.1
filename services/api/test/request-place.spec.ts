import { registerFamilySqlPolicy, accountPersonSql, requestPlace, runFamilyRequest, selectedFamilySql, setRequestPlace } from '../src/common/family/request-place';
import { accountFamiliesSql } from '../src/database/repositories/families';
const A='10000000-0000-4000-8000-000000000001';
const B='10000000-0000-4000-8000-000000000002';
describe('R4 canonical request lifetime',()=>{
  it('T01: concurrent request continuations keep different selected places and clear them on exit',async()=>{
    let release:()=>void=()=>undefined;
    const barrier=new Promise<void>(resolve=>{release=resolve;});
    const first=runFamilyRequest(async()=>{
      setRequestPlace({accountId:'fictional',familyId:A,personId:'alpha'});
      await barrier; expect(requestPlace()?.familyId).toBe(A);
      expect(accountFamiliesSql('$1')).toContain(`fm.family_id = '${A}'::uuid`);
    });
    await runFamilyRequest(async()=>{
      setRequestPlace({accountId:'fictional',familyId:B,personId:'beta'});
      expect(accountPersonSql('u')).toContain(`place.family_id = '${B}'::uuid`);
      expect(accountPersonSql('u')).not.toContain('u.person_id');
      release(); await first; expect(requestPlace()?.familyId).toBe(B);
    });
    expect(requestPlace()).toBeUndefined(); expect(selectedFamilySql()).toBeUndefined();
  });
  it('T15: disabled/unscoped readers keep the exact legacy projection without a lookup',()=>{
    expect(accountPersonSql('u')).toBe('u.person_id');
    expect(accountFamiliesSql('$1')).toContain('WITH own_families AS');
    setRequestPlace({accountId:'fictional',familyId:A,personId:null});
    expect(requestPlace()).toBeUndefined();
  });
});

it('T14: enabled jobs, sockets and unresolved requests cannot silently build legacy family SQL', () => {
  const stop = registerFamilySqlPolicy(() => true);
  try {
    expect(() => selectedFamilySql()).toThrow('Family SQL requires');
    expect(() => accountFamiliesSql('$1')).toThrow('Family SQL requires');
    expect(() => accountPersonSql('u')).toThrow('Family SQL requires');
    runFamilyRequest(() => {
      setRequestPlace({ accountId:'fictional',familyId:A,personId:'alpha' });
      expect(accountPersonSql('u')).toContain(A);
    });
  } finally { stop(); }
  expect(accountPersonSql('u')).toBe('u.person_id');
});
