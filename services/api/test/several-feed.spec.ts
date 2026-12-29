import { readFileSync } from 'fs';
import { join } from 'path';
import { confirmationCandidatesSql, confirmationBranchCandidatesSql } from '../src/modules/change-requests';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { ExecutionContext, NotFoundException } from '@nestjs/common';
import { randomUUID } from 'crypto';
import { AppConfig, loadAppConfig } from '../src/platform/config/app-config';
import { DatabaseService } from '../src/database/database.service';
import { SeveralFeedSwitch } from '../src/modules/several-feed/several-feed.controller';
import { SeveralFeedService } from '../src/modules/several-feed/several-feed.service';
describe('R13 feed boundaries and fixed database budget',()=>{
  it.each([false,true])('R13-T19 released confirmation SQL and parameters stay byte-for-byte unchanged (private branch %s)',async privateBranch=>{
    const queries=[confirmationCandidatesSql('$1','$2'),confirmationBranchCandidatesSql('$1')];
    for(const [i,file] of ['r13-confirmation-candidates-before.txt','r13-confirmation-branch-before.txt'].entries())
      expect(queries[i]).toBe(readFileSync(join(__dirname,'fixtures',file),'utf8'));
    const user=randomUUID(),person=randomUUID();
    const query=jest.fn(async(sql:string)=>sql.startsWith('SELECT EXISTS')?{rows:[{found:privateBranch}],rowCount:1}:{rows:[],rowCount:privateBranch?1:0});
    const service=Object.assign(Object.create(FamilyAddService.prototype),{
      db:{transaction:(work:(client:{query:typeof query})=>Promise<unknown>)=>work({query})},
      adultMember:async()=>({userId:user,personId:person}),
    }) as FamilyAddService;
    expect(await service.toConfirm(user)).toEqual([]);
    expect(query).toHaveBeenNthCalledWith(1,queries[0],[person,user]);
    if(privateBranch)expect(query).toHaveBeenNthCalledWith(4,queries[1],[user]);
  });
  it.each([undefined,{enabled:false}])('R13-T05 missing/off config hides the route before authentication (%p)',severalFamilies=>{
    const guard=new SeveralFeedSwitch({severalFamilies} as AppConfig);
    const context={switchToHttp:()=>({getRequest:()=>({method:'GET',originalUrl:'/me/home'})})} as unknown as ExecutionContext;
    expect(()=>guard.canActivate(context)).toThrow(new NotFoundException('Not Found'));
  });
  it.each([1,2,3,6,10,50])('R13-T06 %i families use four sequential statements',async count=>{
    const accountId=randomUUID();
    const places=Array.from({length:count},()=>({id:randomUUID(),family_id:randomUUID(),person_id:randomUUID(),role:'MEMBER',
      version:1,policy_version:1,own_name:'Fictional Member',name_english:'Fictional Family',name_nepali:null,
      assignments:[],settings_version:'v1',visibility_setting_count:2,links:[],around_links:[],subjects:[],relatives_generations:2,line_generations:null,birthdays:[]}));
    let active=0,maxActive=0;
    let selectedPlaces=places;
    const query=jest.fn(async(sql:string,params?:unknown[])=>{
      active++;maxActive=Math.max(maxActive,active);await Promise.resolve();active--;
      return sql.includes('R13 places')?{rows:selectedPlaces}:sql.includes('R13 requests')?{rows:[{rows:[],counts:[],answers:[]}]}:{rows:[]};
    });
    const service=new SeveralFeedService({query} as unknown as DatabaseService,loadAppConfig({NODE_ENV:'test'}));
    const page=await service.home(accountId,{});
    expect(page.families).toHaveLength(count);expect(page.unavailable).toEqual([]);
    expect(query).toHaveBeenCalledTimes(4);expect(maxActive).toBe(1);
    for(const [sql] of query.mock.calls)expect(sql).toContain("m.status='ACTIVE'");
    if(count===6) {
      const six=query.mock.calls.map(([sql,params])=>({sql,parameters:params?.length}));
      selectedPlaces=places.slice(0,3);query.mockClear();
      expect((await service.home(accountId,{})).unavailable).toEqual([]);
      expect(query.mock.calls.map(([sql,params])=>({sql,parameters:params?.length}))).toEqual(six);
    }
  });
  it('R13-T07 rejects invalid month ranges and oversized pages before content queries',async()=>{
    const query=jest.fn();const service=new SeveralFeedService({query} as unknown as DatabaseService,loadAppConfig({NODE_ENV:'test'}));
    for(const filter of [{fromMonth:'2027-13'},{fromMonth:'2027-02',toMonth:'2027-01'},{fromMonth:'2027-01',toMonth:'2028-01'},{fromMonth:'2027-01',limit:'51'}])
      await expect(service.events(randomUUID(),filter)).rejects.toThrow();
    expect(query).not.toHaveBeenCalled();
  });
});
