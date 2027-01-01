import type { Request, Response } from 'express';
import { requestQueryBudget, reserveRequestConnection, rememberRequestPrivateBranches, requestPrivateBranches } from '../src/database/request-query-budget';
import { ApplicationSettingsService } from '../src/modules/application-settings';
import { readSignin, rememberSignin, requestSignin } from '../src/modules/auth/request-signin';
import { enforceHalfApprovedWall } from '../src/modules/auth/half-approved-wall';
import { MfaController } from '../src/modules/auth/mfa.controller';
import { MfaService } from '../src/modules/auth/mfa.service';

const inRequest = <T>(work:()=>Promise<T>) => new Promise<T>((resolve,reject)=>{
 requestQueryBudget({path:'/profile/me',method:'GET'} as Request,{} as Response,()=>{work().then(resolve,reject);});
});
describe('SPEED-59 request budgets and fresh reads',()=>{
 it('SPEED-59 at most two connections per HTTP request, including queued work',async()=>{
  await inRequest(async()=>{
   const release1=await reserveRequestConnection(),release2=await reserveRequestConnection();
   let granted=false;
   const third=reserveRequestConnection().then(release=>{granted=true;return release;});
   await Promise.resolve();expect(granted).toBe(false);
   release1();const release3=await third;expect(granted).toBe(true);
   granted=false;const fourth=reserveRequestConnection().then(release=>{granted=true;return release;});
   release1();await Promise.resolve();expect(granted).toBe(false);
   release2();(await fourth)();release3();
  });
 });
 it('SPEED-59 private branch presence is reused only within one read-only request',async()=>{
  await inRequest(async()=>{rememberRequestPrivateBranches(true);expect(requestPrivateBranches()).toBe(true);});
  await inRequest(async()=>{expect(requestPrivateBranches()).toBeUndefined();});
  expect(requestPrivateBranches()).toBeUndefined();
 });
 it('SPEED-59 sign-in is one statement every time; JSON timestamps retain pg Date semantics',async()=>{
  const stamp='2000-01-01T00:00:00.000Z';
  const row={user:{id:'fictional',created_at:stamp},session:{expires_at:stamp,authenticated_at:stamp},roleRecords:[{created_at:stamp}],factor:null};
  const query=jest.fn().mockResolvedValue({rows:[row]});
  const db=Reflect.construct(Object,[]) as Parameters<typeof readSignin>[0];Object.assign(db,{query});
  const first=await readSignin(db,'fictional','session');
  expect(query).toHaveBeenCalledTimes(1);expect(first.session?.expires_at).toEqual(new Date(stamp));
  expect(first.user?.created_at).toEqual(new Date(stamp));expect(first.roleRecords[0].created_at).toEqual(new Date(stamp));
  query.mockResolvedValueOnce({rows:[{...row,user:null,session:null,roleRecords:[]}]});
  expect((await readSignin(db,'fictional','session')).user).toBeNull();expect(query).toHaveBeenCalledTimes(2);
  const actor={id:'fictional'};rememberSignin(actor,first);expect(requestSignin(actor)).toBe(first);
  expect(requestSignin({id:'fictional'})).toBeUndefined();expect(Object.keys(actor)).toEqual(['id']);
 });
 it('SPEED-59 half-approved restrictions consume the fresh snapshot without rereading it',async()=>{
  const query=jest.fn(()=>{throw new Error('Duplicate read');});
  const db=Object.assign(Reflect.construct(Object,[]),{query}) as unknown as Parameters<typeof enforceHalfApprovedWall>[0];
  await expect(enforceHalfApprovedWall(db,'fictional',null,['REGISTERED_USER'],{method:'GET',url:'/community/posts'},{restricted:true,member:false,waiting:true})).rejects.toMatchObject({status:403});
  await expect(enforceHalfApprovedWall(db,'fictional',null,['REGISTERED_USER'],{method:'GET',url:'/community/posts'},{restricted:true,member:true,waiting:true})).resolves.toBeUndefined();
  expect(query).not.toHaveBeenCalled();
 });
 it('SPEED-59 MFA status reuses session and absent factor without a second query',async()=>{
  const actor={id:'fictional',phoneNumber:'',sessionId:'session',roles:[],branchIds:[],roleAssignments:[]};
  const signin={user:null,session:{mfa_verified_at:null},roleRecords:[],factor:null,anyPrivate:false,restricted:false,member:false,waiting:false};
  rememberSignin(actor,signin as Parameters<typeof rememberSignin>[1]);
  const query=jest.fn(()=>{throw new Error('Duplicate read');});
  const mfa=Reflect.construct(MfaService,[{query},{}]) as MfaService;
  const controller=Reflect.construct(MfaController,[mfa,{findById:query}]) as MfaController;
  expect(await controller.status(actor)).toEqual({required:false,eligible:false,enrolled:false,verified:false,generation:0});
  expect(query).not.toHaveBeenCalled();
 });
});
describe('SPEED-59 switch cache',()=>{
 it('SPEED-59 shares concurrent switch reads, expires in five seconds, bypasses cache in transactions',async()=>{
  const clock=jest.spyOn(Date,'now').mockReturnValue(1000);
  const query=jest.fn().mockResolvedValue({rows:[{value:false}]});
  const service=Reflect.construct(ApplicationSettingsService,[{query},{}]) as ApplicationSettingsService;
  try {
   expect(await Promise.all([service.bsConversionApproved(),service.bsConversionApproved()])).toEqual([false,false]);
   expect(query).toHaveBeenCalledTimes(1);
   query.mockResolvedValue({rows:[{value:true}]});
   expect(await service.bsConversionApproved()).toBe(false);
   clock.mockReturnValue(6000);expect(await service.bsConversionApproved()).toBe(true);expect(query).toHaveBeenCalledTimes(2);
   const tx=Reflect.construct(Object,[]) as NonNullable<Parameters<ApplicationSettingsService['bsConversionApproved']>[0]>;
   await service.bsConversionApproved(tx);expect(query).toHaveBeenCalledTimes(3);
  } finally {clock.mockRestore();}
 });
 it('SPEED-59 failed switch reads are retried immediately',async()=>{
  const query=jest.fn().mockRejectedValueOnce(new Error('Fictional outage')).mockResolvedValue({rows:[{value:false}]});
  const service=Reflect.construct(ApplicationSettingsService,[{query},{}]) as ApplicationSettingsService;
  await expect(service.bsConversionApproved()).rejects.toThrow('Fictional outage');
  expect(await service.bsConversionApproved()).toBe(false);expect(query).toHaveBeenCalledTimes(2);
 });
});
