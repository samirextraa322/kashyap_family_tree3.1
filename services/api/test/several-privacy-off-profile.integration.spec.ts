import * as request from 'supertest';
import {execFileSync} from 'child_process';
import {resolve,dirname} from 'path';
import {transpileModule,ModuleKind,ScriptTarget} from 'typescript';
import {ProfileService} from '../src/modules/profile/profile.service';
import {APP_CONFIG,AppConfig} from '../src/platform/config/app-config';
import {twoFamilyFixture,TwoFamilyFixture} from './support/two-family-fixture';
describe('T15 released self-profile serialization',()=>{
 let f:TwoFamilyFixture;
 beforeAll(async()=>{f=await twoFamilyFixture('privacy_off_profile');},60000);
 afterAll(async()=>{await f?.close();});
 it.each(['/me','/profile'])('T15: %s is byte-equal to HEAD with the switch off',async path=>{
  f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled=false;
  const source=execFileSync('git',['show','HEAD:services/api/src/modules/profile/profile.service.ts'],{encoding:'utf8'});
  const filename=resolve(__dirname,'../src/modules/profile/profile.service.ts');
  const compiled=transpileModule(source,{compilerOptions:{module:ModuleKind.CommonJS,target:ScriptTarget.ES2021,experimentalDecorators:true,emitDecoratorMetadata:true}}).outputText;
  const exports:Record<string,unknown>={};
  new Function('require','exports','__filename','__dirname',compiled)((id:string)=>require(id.startsWith('.')?resolve(dirname(filename),id):id),exports,filename,dirname(filename));
  const original=exports.ProfileService as typeof ProfileService;
  const service=f.app.get(ProfileService);
  const signed=jest.spyOn(service,'generateSignedMediaUrl').mockReturnValue('/fictional-stable-media');
  const call=()=>request(f.app.getHttpServer()).get(path).set('Authorization',`Bearer ${f.accounts.M.token}`);
  const old=jest.spyOn(service,'getMe').mockImplementation(function(userId:string,client?:unknown){return original.prototype.getMe.call(service,userId,client);});
  try{
   const before=await call();old.mockRestore();const after=await call();
   expect(before.status).toBe(200);expect(after.status).toBe(200);expect(after.text).toBe(before.text);
  }finally{old.mockRestore();signed.mockRestore();}
 });
});
