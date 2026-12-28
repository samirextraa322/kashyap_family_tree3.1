import * as request from 'supertest';
import {twoFamilyFixture,TwoFamilyFixture} from './support/two-family-fixture';
describe('R12 T01 local self profile and authority metadata',()=>{
 let f:TwoFamilyFixture;
 beforeAll(async()=>{f=await twoFamilyFixture('privacy_profile_regression');},60000);
 afterAll(async()=>{await f?.close();});
 it('T01/T02: self profile never serializes other-family role assignments',async()=>{
  for(const side of [0,1])for(const label of ['M','admin']){
   const home=f.sides[side],other=f.sides[1-side];
   const response=await request(f.app.getHttpServer()).get('/me').set('Authorization',`Bearer ${f.accounts[label].token}`).set('x-family-id',home.family);
   expect(response.status).toBe(200);expect(response.text).not.toContain(other.ids.branchId);expect(response.text).not.toContain(other.ids[label]);
   expect(response.body.personId).toBe(home.ids[label]);
   if(label==='admin')expect(response.body.roles.includes('BRANCH_ADMIN')).toBe(side===0);
  }
 });
 it('T01: updating B self facts changes only B person, never the legacy pin or account fallback',async()=>{
  const before=(await f.db.query('SELECT person_id,unlinked_profile FROM user_accounts WHERE id=$1',[f.accounts.M.id])).rows[0];
  const response=await request(f.app.getHttpServer()).patch('/me').set('Authorization',`Bearer ${f.accounts.M.token}`).set('x-family-id',f.sides[1].family).send({occupation:'BONLY-new-occupation'});
  expect(response.status).toBe(200);
  expect((await f.db.query('SELECT occupation FROM persons WHERE id=$1',[f.sides[1].ids.M])).rows[0].occupation).toBe('BONLY-new-occupation');
  expect((await f.db.query('SELECT occupation FROM persons WHERE id=$1',[f.sides[0].ids.M])).rows[0].occupation).toBeNull();
  expect((await f.db.query('SELECT person_id,unlinked_profile FROM user_accounts WHERE id=$1',[f.accounts.M.id])).rows[0]).toEqual(before);
 });
 it('T01: B self privacy never updates A genealogy fields',async()=>{
  const response=await request(f.app.getHttpServer()).put('/me/privacy').set('Authorization',`Bearer ${f.accounts.M.token}`).set('x-family-id',f.sides[1].family).send({contactVisibility:'PRIVATE'});
  expect(response.status).toBe(200);
  expect((await f.db.query('SELECT phone_visibility FROM persons WHERE id=$1',[f.sides[1].ids.M])).rows[0].phone_visibility).toBe('PRIVATE');
  expect((await f.db.query('SELECT phone_visibility FROM persons WHERE id=$1',[f.sides[0].ids.M])).rows[0].phone_visibility).not.toBe('PRIVATE');
 });

 it('T01/T12: membership revoked after authentication cannot authorize a self write',async()=>{
  const original=f.db.transaction.bind(f.db) as typeof f.db.transaction;
  const before=(await f.db.query('SELECT occupation FROM persons WHERE id=$1',[f.sides[1].ids.M])).rows;
  const revoke=jest.spyOn(f.db,'transaction').mockImplementationOnce(async callback=>{
   await f.db.query("UPDATE family_memberships SET status='ENDED',person_id=NULL,role='MEMBER',ended_at=NOW() WHERE account_id=$1 AND family_id=$2",[f.accounts.M.id,f.sides[1].family]);
   return original(callback);
  });
  try{
   const response=await request(f.app.getHttpServer()).patch('/me').set('Authorization',`Bearer ${f.accounts.M.token}`).set('x-family-id',f.sides[1].family).send({occupation:'BONLY-revoked-write'});
   expect(response.status).toBe(403);expect((await f.db.query('SELECT occupation FROM persons WHERE id=$1',[f.sides[1].ids.M])).rows).toEqual(before);
  }finally{revoke.mockRestore();}
 });

});
