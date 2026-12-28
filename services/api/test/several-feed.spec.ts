import { ExecutionContext, NotFoundException } from '@nestjs/common';
import { randomUUID } from 'crypto';
import { AppConfig, loadAppConfig } from '../src/platform/config/app-config';
import { DatabaseService } from '../src/database/database.service';
import { SeveralFeedSwitch } from '../src/modules/several-feed/several-feed.controller';
import { SeveralFeedService } from '../src/modules/several-feed/several-feed.service';
describe('R13 feed boundaries and fixed database budget',()=>{
  it.each([undefined,{enabled:false}])('R13-T05 missing/off config hides the route before authentication (%p)',severalFamilies=>{
    const guard=new SeveralFeedSwitch({severalFamilies} as AppConfig);
    const context={switchToHttp:()=>({getRequest:()=>({method:'GET',originalUrl:'/me/home'})})} as unknown as ExecutionContext;
    expect(()=>guard.canActivate(context)).toThrow(new NotFoundException('Cannot GET /me/home'));
  });
  it.each([1,2,3,10,50])('R13-T06 %i families use four sequential statements',async count=>{
    const accountId=randomUUID();
    const places=Array.from({length:count},()=>({id:randomUUID(),family_id:randomUUID(),person_id:randomUUID(),role:'MEMBER',
      version:1,policy_version:1,own_name:'Fictional Member',name_english:'Fictional Family',name_nepali:null,
      assignments:[],settings_version:'v1',visibility_setting_count:2,links:[],around_links:[],subjects:[],relatives_generations:2,line_generations:null,birthdays:[]}));
    let active=0,maxActive=0;
    const query=jest.fn(async(sql:string)=>{
      active++;maxActive=Math.max(maxActive,active);await Promise.resolve();active--;
      return sql.includes('R13 places')?{rows:places}:sql.includes('R13 requests')?{rows:[{rows:[],counts:[],answers:[]}]}:{rows:[]};
    });
    const service=new SeveralFeedService({query} as unknown as DatabaseService,loadAppConfig({NODE_ENV:'test'}));
    const page=await service.home(accountId,{});
    expect(page.families).toHaveLength(count);expect(page.unavailable).toEqual([]);
    expect(query).toHaveBeenCalledTimes(4);expect(maxActive).toBe(1);
    for(const [sql] of query.mock.calls)expect(sql).toContain("m.status='ACTIVE'");
  });
  it('R13-T07 rejects invalid month ranges and oversized pages before content queries',async()=>{
    const query=jest.fn();const service=new SeveralFeedService({query} as unknown as DatabaseService,loadAppConfig({NODE_ENV:'test'}));
    for(const filter of [{fromMonth:'2027-13'},{fromMonth:'2027-02',toMonth:'2027-01'},{fromMonth:'2027-01',toMonth:'2028-01'},{fromMonth:'2027-01',limit:'51'}])
      await expect(service.events(randomUUID(),filter)).rejects.toThrow();
    expect(query).not.toHaveBeenCalled();
  });
});
