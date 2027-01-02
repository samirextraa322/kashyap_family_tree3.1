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
      // TRIPS-99: the same statements, without BEGIN/COMMIT around them.
      db:{reading:(work:(client:{query:typeof query})=>Promise<unknown>)=>work({query})},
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
  it('R13-NEWS includes post media, counts, mine, and privacy-checked authorPhoto in 4 statements',async()=>{
    const accountId=randomUUID(),famA=randomUUID(),famB=randomUUID(),pA=randomUUID(),pB=randomUUID();
    const authorAcc=randomUUID(),authorPersonA=randomUUID(),authorPersonB=randomUUID(),postA=randomUUID(),postB=randomUUID(),assetA=randomUUID();
    const places=[
      {id:randomUUID(),family_id:famA,person_id:pA,role:'MEMBER',version:1,policy_version:1,own_name:'Member A',name_english:'Alpha',name_nepali:null,assignments:[],settings_version:'v1',visibility_setting_count:2,links:[],around_links:[],subjects:[],relatives_generations:2,line_generations:null,birthdays:[]},
      {id:randomUUID(),family_id:famB,person_id:pB,role:'MEMBER',version:1,policy_version:1,own_name:'Member B',name_english:'Beta',name_nepali:null,assignments:[],settings_version:'v1',visibility_setting_count:2,links:[],around_links:[],subjects:[],relatives_generations:2,line_generations:null,birthdays:[]},
    ];
    const query=jest.fn(async(sql:string)=>{
      if(sql.includes('R13 places'))return {rows:places};
      if(sql.includes('R13 requests'))return {rows:[{rows:[],counts:[],answers:[]}]};
      if(sql.includes("'POST'::text"))return {rows:[
        {
          id:postA,family_id:famA,kind:'POST',sort:'2027-01-01T10:00:00.000000',
          item:{id:postA,familyId:famA,familyName:'Alpha',kind:'POST',date:'2027-01-01T10:00:00Z',title:'Hello',content:'World',
            category:'DISCUSSION',moderationStatus:'PUBLISHED',fullMembersOnly:false,commentsEnabled:true,
            media:{assetId:assetA,mimeType:'image/png',fileName:'community_a.png'},likesCount:3,isLiked:true,commentsCount:2},
          author_data:{id:authorAcc,person:{id:authorPersonA,profile_visibility:'PUBLIC',living_status:'LIVING',is_minor_protected:false,birth_year_bs:2040},name:'Fictional Author',name_ne:null,name_en:'Fictional Author'},
          author_photo_data:{id:authorPersonA,family_id:famA,branch_id:null,living_status:'LIVING',birth_year_bs:2040,birth_date_bs:null,birth_date_ad:'1984-01-01',is_minor_protected:false,is_archived:false,claimed_user_id:authorAcc,profile_visibility:'PUBLIC',address_visibility:'PUBLIC',dob_visibility:'PUBLIC',phone_visibility:'PRIVATE',asset_id:assetA,thumbnail_id:randomUUID(),thumbnail_checksum:'abc'},
        },
        {
          id:postB,family_id:famB,kind:'POST',sort:'2027-01-01T09:00:00.000000',
          item:{id:postB,familyId:famB,familyName:'Beta',kind:'POST',date:'2027-01-01T09:00:00Z',title:'Minor post',content:'Hidden photo',
            category:'DISCUSSION',moderationStatus:'PUBLISHED',fullMembersOnly:false,commentsEnabled:true,
            media:null,likesCount:0,isLiked:false,commentsCount:0},
          author_data:{id:authorAcc,person:{id:authorPersonB,profile_visibility:'PUBLIC',living_status:'LIVING',is_minor_protected:true,birth_year_bs:2075},name:'Fictional Minor',name_ne:null,name_en:'Fictional Minor'},
          author_photo_data:{id:authorPersonB,family_id:famB,branch_id:null,living_status:'LIVING',birth_year_bs:2075,birth_date_bs:null,birth_date_ad:'2018-01-01',is_minor_protected:true,is_archived:false,claimed_user_id:authorAcc,profile_visibility:'PUBLIC',address_visibility:'PRIVATE',dob_visibility:'PRIVATE',phone_visibility:'PRIVATE',asset_id:randomUUID(),thumbnail_id:randomUUID(),thumbnail_checksum:'def'},
        },
      ]};
      return {rows:[]};
    });
    const service=new SeveralFeedService({query} as unknown as DatabaseService,loadAppConfig({NODE_ENV:'test'}));
    const home=await service.home(accountId,{});
    expect(query).toHaveBeenCalledTimes(4);
    expect(home.news.status).toBe('available');
    const [first,second]=home.news.items;
    expect(first.media?.assetId).toBe(assetA);
    expect(first.likesCount).toBe(3);
    expect(first.isLiked).toBe(true);
    expect(first.commentsCount).toBe(2);
    expect(first.authorPhoto?.personId).toBe(authorPersonA);
    expect(first.authorPhoto?.version).toMatch(/^[a-f0-9]{16}$/);
    expect(second.authorPhoto).toBeUndefined();
    const newsSql=query.mock.calls.find(([sql])=>sql.includes("'POST'::text"))?.[0]??'';
    expect(newsSql).toContain('community_post_media');
    expect(newsSql).toContain('community_reactions');
    expect(newsSql).toContain('community_comments');
    expect(newsSql).toContain('author_photo_data');
  });
});
