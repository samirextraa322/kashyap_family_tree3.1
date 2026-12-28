import { readFileSync } from 'fs';
import { resolve } from 'path';
import { createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('R6/R7 migration 169 additive provenance and rollback', () => {
  let iso: DisposableDatabase;
  const sql=(down=false)=>readFileSync(resolve(__dirname,`../../../database/migrations/169_family_content_sources${down?'.down':''}.sql`),'utf8');
  const run=async(text:string)=>{
    await iso.client.query('BEGIN');
    try {await iso.client.query(text);await iso.client.query('COMMIT');}
    catch(error){await iso.client.query('ROLLBACK');throw error;}
  };
  beforeAll(async()=>{iso=await createDisposableDatabase('mig169');},180000);
  afterAll(async()=>{await iso?.drop();});
  it('T15: unused additive migration rolls back and upgrades without changing legacy content',async()=>{
    await run(sql(true));await run(sql());
    expect((await iso.client.query("SELECT indexname FROM pg_indexes WHERE indexname='community_posts_family_feed_idx'")).rows).toHaveLength(1);
    const account=(await iso.client.query('INSERT INTO user_accounts DEFAULT VALUES RETURNING id')).rows[0].id as string;
    const legacy=(await iso.client.query("INSERT INTO community_posts(author_user_id,title,content,category,status) VALUES($1,'Fictional legacy','Fictional words','DISCUSSION','PUBLISHED') RETURNING id,source_actor",[account])).rows[0];
    expect(legacy.source_actor).toBeNull();
    await run(sql(true));await run(sql());
    expect((await iso.client.query('SELECT id,source_actor FROM community_posts WHERE id=$1',[legacy.id])).rows).toEqual([legacy]);
  });
  it('T03/T07: live membership is required and provenance cannot be discarded or moved',async()=>{
    const family=(await iso.client.query("INSERT INTO families(name_english) VALUES('Fictional source family') RETURNING id")).rows[0].id as string;
    const account=(await iso.client.query('INSERT INTO user_accounts DEFAULT VALUES RETURNING id')).rows[0].id as string;
    await iso.client.query('INSERT INTO family_memberships(account_id,family_id) VALUES($1,$2)',[account,family]);
    const post=(await iso.client.query("INSERT INTO community_posts(author_user_id,family_id,title,content,category,source_actor) VALUES($1,$2,'Fictional source','Fictional words','DISCUSSION',family_content_actor($1,$2)) RETURNING id,source_actor",[account,family])).rows[0];
    expect(post.source_actor).toMatchObject({familyId:family,personId:null});
    await expect(run(sql(true))).rejects.toMatchObject({code:'23514'});
    await expect(iso.client.query('UPDATE community_posts SET source_actor=NULL WHERE id=$1',[post.id])).rejects.toMatchObject({code:'23514'});
    await iso.client.query("UPDATE family_memberships SET status='ENDED',ended_at=NOW() WHERE account_id=$1 AND family_id=$2",[account,family]);
    await expect(iso.client.query('SELECT family_content_actor($1,$2)',[account,family])).rejects.toMatchObject({code:'42501'});
  });
});
