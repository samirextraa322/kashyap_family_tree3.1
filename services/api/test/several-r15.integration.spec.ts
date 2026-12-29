import * as request from 'supertest';
import { twoFamilyFixture, TwoFamilyFixture } from './support/two-family-fixture';

describe('R15 chosen-family rights and settings privacy matrix', () => {
  let f:TwoFamilyFixture;
  const previous=process.env.FAMILIES_START_ENABLED;
  const call=(who:string,method:'get'|'patch',path:string,body?:object,family?:string)=> {
    const req=request(f.app.getHttpServer())[method](path).set('Authorization',`Bearer ${f.accounts[who].token}`);
    if(family) req.set('x-family-id',family);
    return req.send(body);
  };
  beforeAll(async()=> {process.env.FAMILIES_START_ENABLED='true';f=await twoFamilyFixture('several_r15');},180000);
  afterAll(async()=> {if(f)await f.close();if(previous===undefined)delete process.env.FAMILIES_START_ENABLED;else process.env.FAMILIES_START_ENABLED=previous;});
  it('R15 rights reflect live family-local assignments, including their branches',async()=> {
    const [a,b]=f.sides;
    await f.db.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'BRANCH_VERIFIER',$2),($1,'CULTURAL_HISTORIAN',$3)",[f.accounts.M.id,a.ids.branchId,b.ids.branchId]);
    const result=await call('M','get','/families/mine').expect(200);
    expect(result.body.families).toEqual(expect.arrayContaining([
      expect.objectContaining({familyId:a.family,rights:{owner:false,admin:false,assignments:expect.arrayContaining([{role:'BRANCH_VERIFIER',branchId:a.ids.branchId}])}}),
      expect.objectContaining({familyId:b.family,rights:{owner:false,admin:false,assignments:expect.arrayContaining([{role:'CULTURAL_HISTORIAN',branchId:b.ids.branchId}])}}),
    ]));
    const cedar=result.body.families.find((entry:{familyId:string})=>entry.familyId===a.family);
    expect(cedar.rights.assignments).not.toEqual(expect.arrayContaining([expect.objectContaining({branchId:b.ids.branchId})]));
    await f.db.query("DELETE FROM user_roles WHERE user_id=$1 AND role='BRANCH_VERIFIER'",[f.accounts.M.id]);
    const renewed=await call('M','get','/families/mine').expect(200);
    expect(JSON.stringify(renewed.body)).not.toContain('BRANCH_VERIFIER');
  });
  it('R15 owner/admin settings do not travel to family B; mismatched selectors refuse',async()=> {
    const [a,b]=f.sides;
    await call('admin','patch',`/families/${a.family}`,{nameEnglish:'Fictional Cedar'},a.family).expect(200);
    await call('admin','patch',`/families/${b.family}`,{nameEnglish:'Fictional foreign'},b.family).expect(403);
    await call('admin','patch',`/families/${a.family}`,{nameEnglish:'Fictional conflict'},b.family).expect(403);
    for(const who of ['M','outsider','waiting','left']) {
      const response=await call(who,'patch',`/families/${a.family}`,{nameEnglish:'Fictional denied'},a.family);
      expect([403,404]).toContain(response.status);
    }
    const unchanged=await f.db.query<{name_english:string}>('SELECT name_english FROM families WHERE id=$1',[a.family]);
    expect(unchanged.rows[0].name_english).toBe('Fictional Cedar');
  });
});
