import * as request from 'supertest';
import { performance } from 'perf_hooks';
import { Client } from 'pg';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';

/** A repeatable local measurement, not a statistical latency guarantee. No invented calendar values. */
describe('R6/R7 5,000-person family feed comparison',()=>{
  let f:FamilyFixture, config:AppConfig, token:string;
  beforeAll(async()=>{
    f=await familyFixture('several_content_speed');config=f.app.get<AppConfig>(APP_CONFIG);
    const actor=await f.member('Fictional Speed Member',{visibility:'PUBLIC'});
    await f.db.query(`INSERT INTO family_memberships(account_id,family_id,person_id)
      SELECT $1,p.family_id,p.id FROM persons p WHERE p.id=$2`,[actor.userId,actor.personId]);
    await f.db.query(`WITH people AS (
      INSERT INTO persons(branch_id,gender,living_status,profile_visibility)
      SELECT $1,'FEMALE','LIVING','VERIFIED_COMMUNITY' FROM generate_series(1,4999) RETURNING id)
      INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary)
      SELECT id,'en','Fictional','Member','Fictional Member',TRUE FROM people`,[f.branchId]);
    await f.db.query(`INSERT INTO community_posts(author_user_id,title,content,category,status)
      VALUES($1,'Fictional speed post','Fictional words','DISCUSSION','PUBLISHED')`,[actor.userId]);
    token=await f.token(actor.userId);
  },180000);
  afterAll(async()=>{if(config)config.severalFamilies.enabled=false;await f?.close();});
  it('T03/T15: identical content and one canonical context read; record p50/p95 at 5,000 people',async()=>{
    const sample=async(enabled:boolean)=>{
      config.severalFamilies.enabled=enabled;
      let calls=0;const original=Client.prototype.query;
      const spy=jest.spyOn(Client.prototype,'query').mockImplementation(function(this:Client,...args:unknown[]){calls++;return Reflect.apply(original,this,args);});
      const start=performance.now();
      try {
        const result=await request(f.app.getHttpServer()).get('/community/posts?q=Fictional').set('Authorization',`Bearer ${token}`).expect(200);
        const body: {items:Array<Record<string,unknown>>;nextCursor:null}=result.body;
        for(const item of body.items)delete item.familyId;
        return {ms:performance.now()-start,calls,body};
      }finally{spy.mockRestore();}
    };
    await sample(false);await sample(true);
    const off:number[]=[],on:number[]=[];
    for(let n=0;n<7;n++){
      const disabled=await sample(false),enabled=await sample(true);
      expect(enabled.body).toEqual(disabled.body);expect(enabled.calls).toBe(disabled.calls+1);
      off.push(disabled.ms);on.push(enabled.ms);
    }
    const stats=(values:number[])=>{values.sort((a,b)=>a-b);return {p50:Math.round(values[3]*10)/10,p95:Math.round(values[6]*10)/10};};
    console.info(JSON.stringify({fixturePeople:5000,communityOffMs:stats(off),communityOnMs:stats(on)}));
  },180000);
});
