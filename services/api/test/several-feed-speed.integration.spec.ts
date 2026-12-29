import * as request from 'supertest';
import { performance } from 'perf_hooks';
import { privacyApp } from './support/privacy-app';
import { hiddenPersonsSql, feedHiddenPeopleSql } from '../src/database/repositories/branch-wall';
import { runFamilyRequest, setRequestPlace } from '../src/common/family/request-place';
import { severalCircleSetsSql, severalCircleDataSql } from '../src/modules/genealogy';
import { APP_CONFIG, AppConfig } from '../src/platform/config/app-config';
import { mkdirSync, writeFileSync } from 'fs';
import { join } from 'path';

const planners:ReadonlyArray<'default'|'hash-off'|'nest-off'|'generic'>=process.env.SEVERAL_SPEED_VARIANTS==='1'
  ? ['default','hash-off','nest-off','generic'] : ['default'];

/** Fictional five-generation trees; the session must really support LLVM JIT. */
describe.each([3,6])('R13 feed families: %i', familyCount => {
describe.each(['fresh','empty-analyzed','analyzed'] as const)('R13 feed planner: %s', state => {
  let f: Awaited<ReturnType<typeof privacyApp>>;
  let account: string, token: string;
  const trees:Array<{family:string;people:string[];author:string}>=[];
  const tables = ['persons','parent_links','spouse_links','calendar_events','community_posts','person_names'];
  beforeAll(async () => {
    f = await privacyApp('several_speed');
    f.app.get<AppConfig>(APP_CONFIG).severalFamilies.enabled=true;
    for(const table of tables)await f.db.query(`ALTER TABLE ${table} SET (autovacuum_enabled=false)`);
    // Source tables are empty before this fixture inserts its rows.
    for(const table of tables)expect((await f.db.query<{n:number}>(`SELECT count(*)::int AS n FROM ${table}`)).rows[0].n).toBe(0);
    if(state==='empty-analyzed')for(const table of tables)await f.db.query(`ANALYZE ${table}`);
    account=await f.account();token=await f.token(account);
    for(let familyIndex=0;familyIndex<familyCount;familyIndex++) {
      const author=await f.account();
      const family=(await f.db.query<{id:string}>("INSERT INTO families(name_english) VALUES('Fictional speed family') RETURNING id")).rows[0].id;
      const people=(await f.db.query<{id:string}>(`INSERT INTO persons(family_id,gender,living_status,profile_visibility)
        SELECT $1,'UNKNOWN','LIVING','PUBLIC' FROM generate_series(1,300) RETURNING id`,[family])).rows.map(p=>p.id);
      trees.push({family,people,author});
      await f.db.query(`INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary)
        SELECT id,'en','Fictional','Relative','Fictional Relative',true FROM persons WHERE family_id=$1`,[family]);
      // Each generation pairs descendants with spouses from outside their line.
      const generations=[people.slice(0,2),people.slice(2,8),people.slice(8,26),people.slice(26,80),people.slice(80)];
      const parents:Array<{parent:string;child:string}>=[],spouses:Array<{a:string;b:string}>=[];
      for(let g=0;g<generations.length;g++) {
        const generation=generations[g];
        for(let i=0;i+1<generation.length;i+=2) {
          spouses.push({a:generation[i],b:generation[i+1]});
          if(g>0) {
            const previous=generations[g-1],pair=(Math.floor(i/6)%Math.floor(previous.length/2))*2;
            parents.push({parent:previous[pair],child:generation[i]},{parent:previous[pair+1],child:generation[i]});
          }
        }
      }
      await f.db.query(`INSERT INTO parent_links(family_id,parent_id,child_id,parent_type,confidence)
        SELECT $1,x.parent,x.child,'BIOLOGICAL','VERIFIED' FROM jsonb_to_recordset($2::jsonb) x(parent uuid,child uuid)`,[family,JSON.stringify(parents)]);
      await f.db.query(`INSERT INTO spouse_links(family_id,person_id,spouse_id,confidence,status)
        SELECT $1,x.a,x.b,'VERIFIED','CURRENT' FROM jsonb_to_recordset($2::jsonb) x(a uuid,b uuid)`,[family,JSON.stringify(spouses)]);
      await f.db.transaction(async tx=>{
        await tx.query("SET LOCAL kft.several_family_fixture='on'");
        await tx.query('UPDATE persons SET is_claimed=true,claimed_user_id=$1 WHERE id=$2',[account,people[298]]);
        await tx.query('UPDATE user_accounts SET person_id=COALESCE(person_id,$2) WHERE id=$1',[account,people[298]]);
        await tx.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[account,family,people[298]]);
        await tx.query('UPDATE persons SET is_claimed=true,claimed_user_id=$1 WHERE id=$2',[author,people[299]]);
        await tx.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1',[author,people[299]]);
        await tx.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3)',[author,family,people[299]]);
      });
      await f.db.query(`INSERT INTO calendar_events(host_user_id,family_id,title,event_type,audience_scope,is_public,starts_at)
        SELECT $1,$2,'Fictional speed event','GENERAL_EVENT','PUBLIC',true,NOW()+INTERVAL '2 days' FROM generate_series(1,100)`,[author,family]);
      await f.db.query(`INSERT INTO community_posts(author_user_id,family_id,title,content,category,status,audience)
        SELECT $1,$2,'Fictional speed post','Fictional content','DISCUSSION','PUBLISHED','EVERYONE' FROM generate_series(1,100)`,[author,family]);
    }
    if(state==='analyzed')for(const table of tables)await f.db.query(`ANALYZE ${table}`);
    else expect((await f.db.query<{n:number}>('SELECT count(*)::int AS n FROM pg_stats WHERE tablename=ANY($1::text[])',[tables])).rows[0].n).toBe(0);
  },60000);
  afterAll(async()=>{await f?.close();});
  it.each(planners)('R13-SPEED each data statement <1s (%s)',async(planner)=>{
    const client=await f.db.getClient();
    const times:Array<{label:string;ms:number}>=[];
    let active=0,maxActive=0;
    try {
      await client.query("SET statement_timeout='5s'");
      await client.query('SET jit=on');await client.query('SET jit_above_cost=0');
      // A diagnostic run may exercise SQL without JIT, but can never be reported as JIT proof.
      if(process.env.SEVERAL_SPEED_NO_JIT!=='1' && !(await client.query<{available:boolean}>('SELECT pg_jit_available() AS available')).rows[0].available) {
        throw new Error('R13-SPEED requires JIT-capable PostgreSQL: pg_jit_available() is false');
      }
      if(planner==='hash-off')await client.query('SET enable_hashjoin=off');
      if(planner==='nest-off')await client.query('SET enable_nestloop=off');
      if(planner==='generic')await client.query('SET plan_cache_mode=force_generic_plan');
      let serial:Promise<unknown>=Promise.resolve();
      let statement=0;
      const spy=jest.spyOn(f.db,'query').mockImplementation(async(sql,params,tx)=>{
        const data=sql.includes('R13 places')||sql.includes('R13 requests')||sql.includes('candidates AS');
        if(tx)throw new Error('Unexpected endpoint transaction outside the bounded session');
        const label=!data?'auth':sql.includes('R13 places')?'places':sql.includes('R13 requests')?'requests':sql.includes("'POST'::text")?'news':'dates';
        const start=performance.now();if(data){active++;maxActive=Math.max(maxActive,active);}
        let elapsed:number|undefined;
        try {
          // Named queries make force_generic_plan effective; parameters stay out of the report.
          const work=serial.then(()=>client.query({text:sql,values:params,name:planner==='generic'?`r13-${state}-${++statement}`:undefined}));
          serial=work.catch(()=>undefined);
          const result=await work;
          elapsed=performance.now()-start;
          return result;
        } finally {
          if(data)active--;times.push({label,ms:elapsed??performance.now()-start});
          const directory=process.env.SEVERAL_SPEED_EXPLAIN_DIR;
          if(data) {
            if(directory)mkdirSync(directory,{recursive:true});
            // Keep the same five-second bound even for diagnostics of a cancelled query.
            if(elapsed===undefined)await client.query('SET jit=off');
            try {
              const plan=await client.query('EXPLAIN (ANALYZE, SETTINGS, FORMAT JSON) '+sql,params);
              const report=plan.rows[0]['QUERY PLAN'][0];
              console.info('R13-SPEED-PLAN',familyCount,state,planner,label,JSON.stringify({planningMs:report['Planning Time'],jit:report.JIT??null,executionMs:report['Execution Time'],settings:report.Settings}));
              if(directory)writeFileSync(join(directory,`${familyCount}-${state}-${planner}-${label}-${times.length}.json`),JSON.stringify(plan.rows[0]['QUERY PLAN'],null,2));
            } finally {if(elapsed===undefined)await client.query('SET jit=on');}
          }
        }
      });
      try {
        for(const path of ['/me/home',`/me/events?fromMonth=${new Date(Date.now()+2*86400000).toISOString().slice(0,7)}`]) {
          const response=await request(f.app.getHttpServer()).get(path).set('Authorization',`Bearer ${token}`).expect(200);
          expect(response.body.unavailable).toEqual([]);expect(response.body.families).toHaveLength(familyCount);
          if(path==='/me/home') {
            expect(response.body.comingDates.items).toHaveLength(20);expect(response.body.news.items).toHaveLength(20);
          } else expect(response.body.events.items).toHaveLength(20);
        }
        expect(maxActive).toBe(1);expect(times.filter(t=>t.label!=='auth').map(t=>t.label)).toEqual(['places','dates','news','requests','places','dates']);
        expect(times.filter(t=>t.ms>=1000)).toEqual([]);
      } finally {console.info('R13-SPEED',familyCount,state,planner,times.map(t=>`${t.label}:${t.ms.toFixed(1)}ms`).join(' '));spy.mockRestore();}
    } finally {await client.query('RESET ALL');client.release();}
  },30000);
  it('R13-SPEED-CIRCLES family-keyed walks equal the canonical per-place walks',async()=>{
    const prefix=`WITH live AS MATERIALIZED (SELECT family_id,person_id FROM family_memberships WHERE account_id=$1 AND status='ACTIVE'),
      reach AS (SELECT (max(value::text) FILTER(WHERE setting_key='visibility.relatives_generations'))::int AS relatives_generations,
        NULLIF((max(value::text) FILTER(WHERE setting_key='visibility.family_line_generations'))::int,0) AS line_generations
        FROM application_settings WHERE setting_key IN ('visibility.relatives_generations','visibility.family_line_generations'))`;
    interface CircleRow {family_id:string;links:Array<{kind:string;a:string;b:string}>;around_links:Array<{kind:string;a:string;b:string}>;subjects:Array<{id:string;profile_visibility:string;deceased:boolean;living_minor:boolean;show_in_family_line:boolean}>}
    await f.db.transaction(async tx=>{
      await tx.query('SET LOCAL jit=off');
      const batched=(await tx.query<CircleRow>(`${prefix} SELECT * FROM (${severalCircleSetsSql()}) sets`,[account])).rows;
      const canonical=(await tx.query<CircleRow>(`${prefix} SELECT m.family_id,c.* FROM live m CROSS JOIN reach CROSS JOIN LATERAL (${severalCircleDataSql()}) c`,[account])).rows;
      const edges=(rows:CircleRow['links'])=>rows.map(r=>[r.kind,r.a,r.b].join(':')).sort();
      const subjects=(rows:CircleRow['subjects'])=>rows.map(r=>JSON.stringify([r.id,r.profile_visibility,r.deceased,r.living_minor,r.show_in_family_line])).sort();
      expect(batched).toHaveLength(familyCount);
      for(const row of canonical) {
        const found=batched.find(b=>b.family_id===row.family_id)!;
        expect(edges(found.links)).toEqual(edges(row.links));expect(edges(found.around_links)).toEqual(edges(row.around_links));
        expect(subjects(found.subjects)).toEqual(subjects(row.subjects));
      }
    });
  },30000);
  it('R13-SPEED-POLICY batch branch sets preserve consent and blocks',async()=>{
    const {family,people,author}=trees[0];
    const branches=(await f.db.query<{id:string}>(`INSERT INTO family_branches(family_id,name_english,is_private)
      VALUES($1,'Fictional public branch',false),($1,'Fictional private branch',true) RETURNING id`,[family])).rows.map(b=>b.id);
    try {
      await f.db.query(`INSERT INTO family_branch_roots(person_id,branch_id,family_id,is_first)
        VALUES($1,$2,$3,true),($4,$5,$3,false)`,[people[0],branches[0],family,people[298],branches[1]]);
      for(const blocked of [false,true]) {
        if(blocked)await f.db.query('INSERT INTO chat_blocks(blocker_id,blocked_id) VALUES($1,$2)',[account,author]);
        for(const reader of [account,author])await runFamilyRequest(async()=>{
          setRequestPlace({accountId:reader,familyId:family,personId:reader===account?people[298]:people[299]});
          await f.db.transaction(async tx=>{
            await tx.query("SET LOCAL statement_timeout='5s'");
            // Compare the old policy's results independently of its JIT compilation cost.
            await tx.query('SET LOCAL jit=off');
            const canonical=(await tx.query<{person_id:string}>(hiddenPersonsSql('$1::uuid'),[reader])).rows.map(r=>r.person_id).sort();
            const batched=(await tx.query<{person_id:string}>(hiddenPersonsSql('$1::uuid',true),[reader])).rows.map(r=>r.person_id).sort();
            expect(batched).toEqual(canonical);expect(batched.length).toBeGreaterThan(0);
            const keyed=(await tx.query<{family_id:string;person_id:string}>(feedHiddenPeopleSql('$1::uuid',
              "SELECT family_id FROM family_memberships WHERE account_id=$1 AND status='ACTIVE'"),[reader])).rows;
            expect(keyed.filter(r=>r.family_id===family).map(r=>r.person_id).sort()).toEqual(canonical);
          });
        });
      }
    } finally {
      await f.db.query('DELETE FROM chat_blocks WHERE blocker_id=$1 AND blocked_id=$2',[account,author]);
      await f.db.query('DELETE FROM family_branch_roots WHERE branch_id=ANY($1::uuid[])',[branches]);
      await f.db.query('DELETE FROM family_branches WHERE id=ANY($1::uuid[])',[branches]);
    }
  },30000);

});

});
