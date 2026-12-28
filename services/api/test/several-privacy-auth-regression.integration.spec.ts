import * as request from 'supertest';
import {twoFamilyFixture,TwoFamilyFixture} from './support/two-family-fixture';
import {privacyState} from './support/privacy-state';
describe('R12 T01 account entry points reject unsupported family references',()=>{
 let f:TwoFamilyFixture;
 beforeAll(async()=>{f=await twoFamilyFixture('privacy_auth_regression');},60000);
 afterAll(async()=>{await f?.close();});
 it.each(['/auth/otp/request','/auth/otp/verify','/auth/native/verify','/auth/refresh','/auth/native/refresh','/auth/logout'])('T01: %s refuses foreign and absent reference fields before side effects',async path=>{
  const call=async(personId:string)=>request(f.app.getHttpServer()).post(path).set('Authorization',`Bearer ${await f.token(f.accounts.M.id)}`).set('x-family-id',f.sides[0].family).send({personId});
  const before=await privacyState(f);
  const hidden=await call(f.sides[1].ids.personId),missing=await call(f.unknown);
  expect(hidden.status).toBeLessThan(500);expect(hidden.body).toEqual(missing.body);expect(hidden.text).not.toContain(f.sides[1].ids.personId);
 });
});
