import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { twoFamilyFixture, TwoFamilyFixture } from './support/two-family-fixture';
import { privacyMatrix } from './support/privacy-matrix';

// Written for the manager's hosted database runner; never run locally for REPORTS-94.
privacyMatrix(0, 1, false, ['/me/open-reports']);
describe('REPORTS-94 open report kinds and privacy', () => {
  let f: TwoFamilyFixture;
  const kinds = ['COMMENT','POST','EVENT','EVENT_PHOTO','CHAT_MESSAGE'];
  beforeAll(async () => {
    f = await twoFamilyFixture('open_reports_94');
    for (const side of f.sides) {
      const author = f.accounts[side === f.sides[0] ? 'a' : 'b'].id;
      const reporter = f.accounts.M.id;
      const comment = (await f.db.query<{id:string}>(
        "INSERT INTO community_comments(post_id,author_user_id,content) VALUES($1,$2,'Fictional secret comment') RETURNING id", [side.ids.postId,author])).rows[0].id;
      side.ids.reportCommentId=comment;
      const photo = (await f.db.query<{id:string}>(
        'INSERT INTO calendar_event_photos(event_id,asset_id,uploader_user_id,client_upload_id) VALUES($1,$2,$3,$4) RETURNING id',
        [side.ids.eventId,side.ids.assetId,author,randomUUID()])).rows[0].id;
      await f.db.query("INSERT INTO community_comment_reports(comment_id,reporter_user_id,category,reason) VALUES($1,$2,'OTHER','Fictional secret reason')", [comment,reporter]);
      await f.db.query("INSERT INTO community_reports(post_id,reporter_user_id,reason) VALUES($1,$2,'Fictional secret reason')", [side.ids.postId,reporter]);
      for (const [kind,target] of [['EVENT',side.ids.eventId],['EVENT_PHOTO',photo]]) {
        await f.db.query("INSERT INTO content_reports(target_type,target_id,event_id,reporter_user_id,reason) VALUES($1,$2,$3,$4,'Fictional secret reason')", [kind,target,side.ids.eventId,reporter]);
      }
      await f.db.query("INSERT INTO chat_message_reports(message_id,reporter_id,reason) VALUES($1,$2,'Fictional secret reason')", [side.ids.messageId,reporter]);
    }
  }, 60000);
  afterAll(async () => { await f?.close(); });
  const get = (label:string, family:string) => request(f.app.getHttpServer()).get('/me/open-reports')
    .set('Authorization',`Bearer ${f.accounts[label].token}`).set('x-family-id',family);
  it.each(kinds)('%s is discoverable without reporter, words or picture', async kind => {
    const response = await get('admin', f.sides[0].family).expect(200);
    expect(response.body.items).toEqual(expect.arrayContaining([expect.objectContaining({kind})]));
    expect(response.body.total).toBe(5);
    for (const item of response.body.items as Array<Record<string,unknown>>) {
      expect(Object.keys(item).sort()).toEqual(['kind','id','reviewId','postId','eventId','description','reportedAt','reportCount'].sort());
    }
    const wire = JSON.stringify(response.body);
    for (const secret of ['Fictional secret',f.accounts.M.id,f.sides[0].ids.assetId,'AONLY-post','AONLY-message','BONLY']) expect(wire).not.toContain(secret);
  });
  it('a member and an admin visiting their other family get no cases', async () => {
    expect((await get('a',f.sides[0].family).expect(200)).body).toEqual({items:[],total:0});
    expect((await get('admin',f.sides[1].family).expect(200)).body).toEqual({items:[],total:0});
    const foreign = await get('a',f.sides[1].family);
    expect([403,404]).toContain(foreign.status);
  });
  it('a branch admin gets branch cases, but no central chat moderation', async () => {
    const side=f.sides[0];
    await f.db.query('UPDATE community_posts SET branch_id=$1 WHERE id=$2',[side.ids.branchId,side.ids.postId]);
    await f.db.query('UPDATE calendar_events SET branch_id=$1 WHERE id=$2',[side.ids.branchId,side.ids.eventId]);
    await f.db.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'BRANCH_ADMIN',$2)",[f.accounts.M.id,side.ids.branchId]);
    // Another report on that comment is readable even though M cannot read their own case.
    await f.db.query("INSERT INTO community_comment_reports(comment_id,reporter_user_id,category,reason) VALUES($1,$2,'OTHER','Another fictional reason')",[side.ids.reportCommentId,f.accounts.admin.id]);
    try {
      const response=await get('M',side.family).expect(200);
      expect(response.body.items.map((item:{kind:string})=>item.kind).sort()).toEqual(['COMMENT']);
    } finally {
      await f.db.query('UPDATE community_posts SET branch_id=NULL WHERE id=$1',[side.ids.postId]);
      await f.db.query('UPDATE calendar_events SET branch_id=NULL WHERE id=$1',[side.ids.eventId]);
    }
  });
  it('a private branch withholds every reported kind behind its wall', async () => {
    const side=f.sides[0];
    const branch=(await f.db.query<{id:string}>("INSERT INTO family_branches(family_id,name_english,is_private) VALUES($1,'Fictional private branch',true) RETURNING id",[side.family])).rows[0].id;
    await f.db.query('INSERT INTO family_branch_roots(person_id,branch_id,family_id,is_first) VALUES($1,$2,$3,true)',[side.ids.unclaimed,branch,side.family]);
    await f.db.query("INSERT INTO parent_links(parent_id,child_id,confidence) VALUES($1,$2,'VERIFIED')",[side.ids.unclaimed,side.ids.a]);
    try {
      const response=await get('admin',side.family).expect(200);
      expect(response.body).toEqual({items:[],total:0});
    } finally {
      await f.db.query('UPDATE family_branches SET is_private=false WHERE id=$1',[branch]);
    }
  });
  it('counts every target, groups repeat reports and takes the oldest 50', async () => {
    const side=f.sides[0], postIds:string[]=[];
    try {
      for (let i=0;i<51;i++) {
        const post=(await f.db.query<{id:string}>("INSERT INTO community_posts(author_user_id,family_id,title,content,category,status) VALUES($1,$2,'Fictional title','Fictional words','DISCUSSION','PUBLISHED') RETURNING id",[f.accounts.a.id,side.family])).rows[0].id;
        postIds.push(post);
        await f.db.query("INSERT INTO community_reports(post_id,reporter_user_id,reason,created_at) VALUES($1,$2,'Fictional report',NOW()+INTERVAL '1 day')",[post,f.accounts.M.id]);
      }
      const response=await get('admin',side.family).expect(200);
      expect(response.body.total).toBe(56);
      expect(response.body.items).toHaveLength(50);
      const times=response.body.items.map((item:{reportedAt:string})=>item.reportedAt) as string[];
      expect(times).toEqual([...times].sort());
      expect(response.body.items.find((item:{kind:string})=>item.kind==='COMMENT').reportCount).toBe(1);
    } finally {
      await f.db.query('DELETE FROM community_reports WHERE post_id=ANY($1::uuid[])',[postIds]);
      await f.db.query('DELETE FROM community_posts WHERE id=ANY($1::uuid[])',[postIds]);
    }
  });
  it.each([
    ['community_posts','author_user_id','postId','POST'],
    ['calendar_events','host_user_id','eventId','EVENT'],
    ['chat_messages','sender_id','messageId','CHAT_MESSAGE'],
  ])('excludes a viewer as %s.%s',async(table,column,key,kind)=>{
    const side=f.sides[0], target=side.ids[key];
    const old=(await f.db.query<Record<string,string>>(`SELECT ${column} FROM ${table} WHERE id=$1`,[target])).rows[0][column];
    try {
      await f.db.query(`UPDATE ${table} SET ${column}=$1 WHERE id=$2`,[f.accounts.admin.id,target]);
      const answer=await get('admin',side.family).expect(200);
      expect(answer.body.items.some((item:{kind:string})=>item.kind===kind)).toBe(false);
      if(kind==='EVENT')expect(answer.body.items.some((item:{kind:string})=>item.kind==='EVENT_PHOTO')).toBe(true);
    } finally {await f.db.query(`UPDATE ${table} SET ${column}=$1 WHERE id=$2`,[old,target]);}
  });
  it('ignores the viewer report but counts another report of the same message',async()=>{
    const side=f.sides[0];
    await f.db.query("INSERT INTO chat_message_reports(message_id,reporter_id,reason) VALUES($1,$2,'Fictional own report')",[side.ids.messageId,f.accounts.admin.id]);
    try {
      const answer=await get('admin',side.family).expect(200);
      expect(answer.body.items.find((item:{kind:string})=>item.kind==='CHAT_MESSAGE').reportCount).toBe(1);
      await f.db.query('DELETE FROM chat_message_reports WHERE message_id=$1 AND reporter_id=$2',[side.ids.messageId,f.accounts.M.id]);
      expect((await get('admin',side.family).expect(200)).body.items.some((item:{kind:string})=>item.kind==='CHAT_MESSAGE')).toBe(false);
    } finally {
      await f.db.query('DELETE FROM chat_message_reports WHERE message_id=$1',[side.ids.messageId]);
      await f.db.query("INSERT INTO chat_message_reports(message_id,reporter_id,reason) VALUES($1,$2,'Fictional restored report')",[side.ids.messageId,f.accounts.M.id]);
    }
  });
  it('suspended and removed accounts cannot read metadata', async () => {
    expect([401,403]).toContain((await get('suspended',f.sides[0].family)).status);
    await f.db.query('UPDATE user_accounts SET deleted_at=now(),is_active=false WHERE id=$1',[f.accounts.a.id]);
    expect([401,403]).toContain((await get('a',f.sides[0].family)).status);
  });
});
