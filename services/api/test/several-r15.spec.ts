import { FamilyDetailDto } from '@kashyap/contracts';
import { FIRST_FAMILY_ID } from '../src/database/repositories/families';
import { Response, Request } from 'express';
import { CapabilitiesController } from '../src/modules/capabilities/capabilities.controller';
import { AppConfig } from '../src/platform/config/app-config';
import { capabilities } from '../src/modules/capabilities/capabilities';
import { FamiliesService } from '../src/modules/families/families.service';
import { DatabaseService } from '../src/database/database.service';
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { runFamilyRequest, registerFamilySqlPolicy } from '../src/common/family/request-place';

const A='11111111-1111-4111-8111-111111111111';
describe('R15 explicit capability and live local rights', () => {
  let unregister: (()=>void) | undefined;
  afterEach(() => unregister?.());
  it.each([false,true])('R15 capability switch %s preserves off payload bytes', async enabled => {
    let body: unknown;
    const response = {setHeader: jest.fn(), status: jest.fn().mockReturnThis(), json: (value:unknown) => {body=value;} } as unknown as Response;
    const config={minAppVersion:'1.0.0',severalFamilies:{enabled,backfillsReady:true}} as AppConfig;
    await new CapabilitiesController(config).get({headers:{}} as Request,response);
    const original=capabilities(process.env,'1.0.0',false,true,null);
    expect(JSON.stringify(body)).toBe(JSON.stringify(enabled ? {...original,severalFamilies:true} : original));
  });

  it.each(['OWNER','ADMIN','MEMBER'])('R15 first-family name settings require its locked local membership: %s', async role => {
    unregister=registerFamilySqlPolicy(()=>true);
    const query=jest.fn(async (sql:string)=>({rows:sql.startsWith('SELECT family_id') ? [{family_id:FIRST_FAMILY_ID,role,person_id:A}] : sql.startsWith('SELECT name_nepali') ? [{name_english:'Fictional Cedar',name_nepali:null,origin_place:null}] : []}));
    const db={transaction:async(work:(tx:unknown)=>Promise<unknown>)=>work({query})} as unknown as DatabaseService;
    const recordAuditIntent=jest.fn();
    const service=new FamiliesService(db,{recordAuditIntent} as unknown as AuditOutboxRepository,{} as UserRepository);
    jest.spyOn(service,'one').mockResolvedValue({} as FamilyDetailDto);
    const pending=service.update(A,FIRST_FAMILY_ID,{nameEnglish:'Fictional Willow'});
    if(role==='MEMBER') await expect(pending).rejects.toMatchObject({status:403});
    else {await pending; expect(recordAuditIntent).toHaveBeenCalled();}
    expect(query.mock.calls.some(([sql])=>sql.includes("status='ACTIVE' FOR UPDATE"))).toBe(true);
  });
  it('R15 directory includes only the selected rows live assignments without an extra query', async () => {
    unregister=registerFamilySqlPolicy(()=>true);
    const assignments=[{role:'BRANCH_VERIFIER',branchId:A},{role:'COMMUNITY_MODERATOR',branchId:A},{role:'CULTURAL_HISTORIAN',branchId:A}];
    const query=jest.fn(async (sql:string) => ({rows:sql.startsWith('SELECT family_id FROM family_memberships') ? [{family_id:A}] : sql.includes('SELECT f.picture_asset_id') ? [{id:A,role:'ADMIN',person_id:A,assignments,created_at:'2026-01-01',code_sharing:'EVERYBODY'}] : []}));
    // TRIPS-99: the list is read without BEGIN/COMMIT, through reading().
    const db={query,reading:async (work:(tx:unknown)=>Promise<unknown>)=>work({query})} as unknown as DatabaseService;
    const service=new FamiliesService(db, {} as AuditOutboxRepository, {} as UserRepository);
    const result=await runFamilyRequest(()=>service.mine(A));
    expect(result.families[0]).toMatchObject({rights:{owner:false,admin:true,assignments}});
    expect(query.mock.calls.filter(([sql])=>sql.includes('AS assignments'))).toHaveLength(1);
    expect(query).toHaveBeenCalledTimes(4);
  });
});
