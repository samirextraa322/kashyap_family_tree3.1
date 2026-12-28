import * as request from 'supertest';
import { twoFamilyFixture, TwoFamilyFixture } from './support/two-family-fixture';

describe('R12 T03 foreign profile media existence',()=>{
 let f:TwoFamilyFixture;
 beforeAll(async()=>{f=await twoFamilyFixture('privacy_media_regression');},60000);
 afterAll(async()=>{await f?.close();});
 it.each(['/me','/profile','/claims'])('T03: %s processing and retry conceal foreign avatars like absent assets',async prefix=>{
  for(const side of [0,1])for(const assetKind of ['assetId','sharedAssetId'])for(const method of ['get','post'] as const){
   if(prefix==='/claims'&&method==='post')continue;
   const suffix=method==='get'?'processing':'retry';
   const call=(asset:string)=>request(f.app.getHttpServer())[method](prefix==='/claims'?`/claims/evidence/${asset}`:`${prefix}/media/${asset}/${suffix}`)
    .set('Authorization',`Bearer ${f.accounts.M.token}`).set('x-family-id',f.sides[side].family);
   const hidden=await call(f.sides[1-side].ids[assetKind]),missing=await call(f.unknown);
   expect(hidden.status).toBe(404);expect(hidden.body).toEqual(missing.body);
  }
 });
 it.each(['/me','/profile'])('T01: %s preferences refuse foreign or absent reference fields before writing',async prefix=>{
  const call=(personId:string)=>request(f.app.getHttpServer()).put(`${prefix}/preferences`)
   .set('Authorization',`Bearer ${f.accounts.M.token}`).set('x-family-id',f.sides[0].family).send({personId});
  const before=(await f.db.query('SELECT * FROM notification_preferences WHERE user_id=$1',[f.accounts.M.id])).rows;
  const hidden=await call(f.sides[1].ids.personId),missing=await call(f.unknown);
  expect(hidden.status).toBe(400);expect(hidden.body).toEqual(missing.body);
  expect((await f.db.query('SELECT * FROM notification_preferences WHERE user_id=$1',[f.accounts.M.id])).rows).toEqual(before);
 });

 it('T03: a detached former B avatar cannot become an account-level bypass',async()=>{
  const asset=f.sides[1].ids.sharedAssetId;
  await f.db.query('UPDATE persons SET avatar_asset_id=NULL WHERE id=$1',[f.sides[1].ids.M]);
  const call=(id:string)=>request(f.app.getHttpServer()).get(`/profile/media/${id}`)
   .set('Authorization',`Bearer ${f.accounts.M.token}`).set('x-family-id',f.sides[0].family);
  const hidden=await call(asset),missing=await call(f.unknown);
  expect(hidden.status).toBe(404);expect(hidden.body).toEqual(missing.body);
 });

});
