import * as request from 'supertest';
import {APP_CONFIG,AppConfig} from '../src/platform/config/app-config';
import {twoFamilyFixture,TwoFamilyFixture} from './support/two-family-fixture';
describe('T15 mobile and portal profile payload fields',()=>{
 let f:TwoFamilyFixture;
 beforeAll(async()=>{f=await twoFamilyFixture('privacy_released_profiles');},60000);
 afterAll(async()=>{await f?.close();});
 it.each([false,true])('T15: released profile and preference bodies remain accepted, switch %s',async enabled=>{
  f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled=enabled;
  const send=(path:string,body:object,method:'patch'|'put')=>request(f.app.getHttpServer())[method](path).set('Authorization',`Bearer ${f.accounts.M.token}`).set('x-family-id',f.sides[0].family).send(body);
  await send('/profile/profile',{occupation:'Fictional occupation',education:'Fictional education',biography:'Fictional biography',currentAddress:'Fictional address',privacy:{profileVisibility:'PUBLIC',contactVisibility:'PUBLIC',addressVisibility:'PUBLIC'}},'patch').expect(200);
  await send('/profile/preferences',{pushEnabled:true,smsEnabled:true,emailEnabled:false,familyEventsEnabled:true,juthoAlertsEnabled:true,communityPostsEnabled:false},'put').expect(200);
  if(!enabled){
   const result=await send('/profile/preferences',{pushEnabled:false,legacyExtra:'ignored'},'put').expect(200);
   expect(result.text).not.toContain('legacyExtra');
   await send('/profile/profile',{current_address:'Fictional legacy address',privacySettings:{contactVisibility:'PUBLIC'},legacyExtra:'ignored'},'patch').expect(200);
  }
 });
});
