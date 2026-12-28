import * as request from 'supertest';
import {twoFamilyFixture,TwoFamilyFixture} from './support/two-family-fixture';
import {privacyState} from './support/privacy-state';
describe('R12 T09 source-family delivery receipt',()=>{
 let f:TwoFamilyFixture;
 beforeAll(async()=>{f=await twoFamilyFixture('privacy_receipt');},60000);
 afterAll(async()=>{await f?.close();});
 it.each([0,1])('T09: foreign receipt is absent and cannot change delivery state, direction %i',async side=>{
  const before=await privacyState(f);
  const call=(id:string)=>request(f.app.getHttpServer()).post(`/notifications/${id}/received`).set('Authorization',`Bearer ${f.accounts.M.token}`).set('x-family-id',f.sides[side].family).send({appState:'foreground'});
  const hidden=await call(f.sides[1-side].ids.deliveryId),missing=await call(f.unknown);
  expect(hidden.status).toBe(404);expect(hidden.body).toEqual(missing.body);expect(await privacyState(f)).toEqual(before);
 });
});
