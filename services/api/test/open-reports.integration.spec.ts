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
    // A family's admin holds this row on the family's branch (syncFamilyAdminRoles); it is what opens the website.
    await f.db.query("INSERT INTO user_roles(user_id,role,branch_id,family_grant) VALUES($1,'BRANCH_ADMIN',$2,TRUE)",
      [f.accounts.admin.id, f.sides[0].ids.branchId]);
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
      await f.db.query("DELETE FROM community_comment_reports WHERE reason='Another fictional reason'");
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
  const kindsFor = async (label: string) => (await get(label, f.sides[0].family).expect(200))
    .body.items.map((item: { kind: string }) => item.kind).sort() as string[];
  it('excludes a viewer as the author of a reported comment', async () => {
    const id = f.sides[0].ids.reportCommentId;
    await f.db.query('UPDATE community_comments SET author_user_id=$1 WHERE id=$2', [f.accounts.admin.id, id]);
    try {
      expect(await kindsFor('admin')).toEqual(kinds.filter(k => k !== 'COMMENT').sort());
    } finally {
      await f.db.query('UPDATE community_comments SET author_user_id=$1 WHERE id=$2', [f.accounts.a.id, id]);
    }
  });
  it('excludes a viewer as the uploader of a photo, but not where they may still take it down', async () => {
    const side = f.sides[0];
    await f.db.query('UPDATE calendar_event_photos SET uploader_user_id=$1 WHERE event_id=$2', [f.accounts.admin.id, side.ids.eventId]);
    try {
      // Taking their own photo down is still theirs to decide (content-reports.service.ts).
      expect(await kindsFor('admin')).toContain('EVENT_PHOTO');
    } finally {
      await f.db.query('UPDATE calendar_event_photos SET uploader_user_id=$1 WHERE event_id=$2', [f.accounts.a.id, side.ids.eventId]);
    }
  });
  it.each([
    ['COMMENT', 'community_comment_reports'],
    ['POST', 'community_reports'],
    ['EVENT', 'content_reports'],
    ['EVENT_PHOTO', 'content_reports'],
    ['CHAT_MESSAGE', 'chat_message_reports'],
  ])('a %s the viewer reported is not theirs to answer; another person reporting it still counts', async (kind, table) => {
    const column = table === 'chat_message_reports' ? 'reporter_id' : 'reporter_user_id';
    const only = table === 'content_reports' ? `AND target_type='${kind}'` : '';
    // The other family's report of its own thing stays as it was: this person never sees it.
    const mine = table === 'community_comment_reports' ? 'comment_id IN (SELECT id FROM community_comments WHERE id=$3)'
      : table === 'community_reports' ? 'post_id=$3' : table === 'content_reports' ? 'event_id=$3' : 'message_id=$3';
    const target = f.sides[0].ids[{ COMMENT: 'reportCommentId', POST: 'postId', EVENT: 'eventId', EVENT_PHOTO: 'eventId', CHAT_MESSAGE: 'messageId' }[kind] as string];
    await f.db.query(`UPDATE ${table} SET ${column}=$1 WHERE ${column}=$2 AND ${mine} ${only}`, [f.accounts.admin.id, f.accounts.M.id, target]);
    try {
      expect(await kindsFor('admin')).not.toContain(kind);
      const second = {
        community_comment_reports: "INSERT INTO community_comment_reports(comment_id,reporter_user_id,category,reason) VALUES($1,$2,'OTHER','Fictional second')",
        community_reports: "INSERT INTO community_reports(post_id,reporter_user_id,reason) VALUES($1,$2,'Fictional second')",
        content_reports: `INSERT INTO content_reports(target_type,target_id,event_id,reporter_user_id,reason)
          SELECT target_type,target_id,event_id,$2,'Fictional second' FROM content_reports WHERE event_id=$1 AND target_type='${kind}'`,
        chat_message_reports: "INSERT INTO chat_message_reports(message_id,reporter_id,reason) VALUES($1,$2,'Fictional second')",
      }[table] as string;
      await f.db.query(second, [target, f.accounts.M.id]);
      const answer = await get('admin', f.sides[0].family).expect(200);
      const item = answer.body.items.find((i: { kind: string }) => i.kind === kind);
      // A post or a comment they reported themselves cannot be decided by them at all (moderate refuses it);
      // a comment may still be kept, and an event or message report of another person may be answered.
      if (kind === 'POST') expect(item).toBeUndefined();
      else expect(item.reportCount).toBe(1);
    } finally {
      await f.db.query(`DELETE FROM ${table} WHERE reason='Fictional second'`);
      await f.db.query(`UPDATE ${table} SET ${column}=$1 WHERE ${column}=$2 AND ${mine} ${only}`, [f.accounts.M.id, f.accounts.admin.id, target]);
    }
  });
  it('an appeal the viewer decided before is another admin\'s to answer', async () => {
    const post = f.sides[0].ids.postId;
    const decision = (await f.db.query<{ id: string }>(
      `INSERT INTO community_moderation_decisions(post_id,version,reviewer_user_id,decision,notes)
       VALUES($1,901,$2,'REJECTED','Fictional note') RETURNING id`, [post, f.accounts.admin.id])).rows[0].id;
    await f.db.query("INSERT INTO community_post_appeals(decision_id,post_id,author_user_id,reason) VALUES($1,$2,$3,'Fictional appeal')",
      [decision, post, f.accounts.a.id]);
    try {
      expect(await kindsFor('admin')).toEqual(kinds.filter(k => k !== 'POST').sort());
      await f.db.query('UPDATE community_moderation_decisions SET reviewer_user_id=$1 WHERE id=$2', [f.accounts.b.id, decision]);
      expect(await kindsFor('admin')).toContain('POST');
    } finally {
      await f.db.query('DELETE FROM community_post_appeals WHERE decision_id=$1', [decision]);
      await f.db.query('DELETE FROM community_moderation_decisions WHERE id=$1', [decision]);
    }
  });
  it('an escalated post is listed for the family admin and not for a branch admin', async () => {
    const side = f.sides[0];
    await f.db.query("INSERT INTO community_escalations(post_id,submitted_by,submitted_version,reason) VALUES($1,$2,1,'Fictional escalation')",
      [side.ids.postId, f.accounts.a.id]);
    await f.db.query('UPDATE community_posts SET branch_id=$1 WHERE id=$2', [side.ids.branchId, side.ids.postId]);
    await f.db.query("DELETE FROM user_roles WHERE user_id=$1 AND role='BRANCH_ADMIN'", [f.accounts.M.id]);
    await f.db.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'BRANCH_ADMIN',$2)", [f.accounts.M.id, side.ids.branchId]);
    // Their own report would keep it from them anyway.
    await f.db.query('UPDATE community_reports SET reporter_user_id=$1 WHERE post_id=$2', [f.accounts.b.id, side.ids.postId]);
    try {
      expect(await kindsFor('admin')).toContain('POST');
      expect(await kindsFor('M')).not.toContain('POST');
    } finally {
      await f.db.query('UPDATE community_reports SET reporter_user_id=$1 WHERE post_id=$2', [f.accounts.M.id, side.ids.postId]);
      await f.db.query('UPDATE community_posts SET branch_id=NULL WHERE id=$1', [side.ids.postId]);
      await f.db.query('DELETE FROM community_escalations WHERE post_id=$1', [side.ids.postId]);
    }
  });
  it('tells a moderator the website does not let in nothing they would have to open there', async () => {
    const side = f.sides[0];
    await f.db.query("DELETE FROM user_roles WHERE user_id=$1 AND role<>'VERIFIED_MEMBER'", [f.accounts.M.id]);
    await f.db.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'COMMUNITY_MODERATOR',$2)", [f.accounts.M.id, side.ids.branchId]);
    await f.db.query('UPDATE calendar_events SET branch_id=$1 WHERE id=$2', [side.ids.branchId, side.ids.eventId]);
    await f.db.query('UPDATE community_posts SET branch_id=$1 WHERE id=$2', [side.ids.branchId, side.ids.postId]);
    // Reported by somebody else, so that only the website decides what M is told.
    await f.db.query('UPDATE content_reports SET reporter_user_id=$1 WHERE event_id=$2', [f.accounts.b.id, side.ids.eventId]);
    await f.db.query('UPDATE community_reports SET reporter_user_id=$1 WHERE post_id=$2', [f.accounts.b.id, side.ids.postId]);
    try {
      expect(await kindsFor('M')).toEqual(['POST']);
      await f.db.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'BRANCH_ADMIN',$2)", [f.accounts.M.id, side.ids.branchId]);
      expect(await kindsFor('M')).toEqual(['EVENT', 'EVENT_PHOTO', 'POST']);
    } finally {
      await f.db.query("DELETE FROM user_roles WHERE user_id=$1 AND role<>'VERIFIED_MEMBER'", [f.accounts.M.id]);
      await f.db.query('UPDATE calendar_events SET branch_id=NULL WHERE id=$1', [side.ids.eventId]);
      await f.db.query('UPDATE community_posts SET branch_id=NULL WHERE id=$1', [side.ids.postId]);
      await f.db.query('UPDATE content_reports SET reporter_user_id=$1 WHERE event_id=$2', [f.accounts.M.id, side.ids.eventId]);
      await f.db.query('UPDATE community_reports SET reporter_user_id=$1 WHERE post_id=$2', [f.accounts.M.id, side.ids.postId]);
    }
  });
  const as = (label: string, method: 'get' | 'post', url: string, body?: object) => {
    const call = request(f.app.getHttpServer())[method](url)
      .set('Authorization', `Bearer ${f.accounts[label].token}`).set('x-family-id', f.sides[0].family);
    return body ? call.send(body) : call;
  };

  it('tells an app that decides on the phone (?phone=1) exactly what the resolve routes take from this person', async () => {
    const side = f.sides[0];
    await f.db.query("DELETE FROM user_roles WHERE user_id=$1 AND role<>'VERIFIED_MEMBER'", [f.accounts.M.id]);
    await f.db.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'COMMUNITY_MODERATOR',$2),($1,'COMMUNITY_MODERATOR',NULL)",
      [f.accounts.M.id, side.ids.branchId]);
    await f.db.query('UPDATE calendar_events SET branch_id=$1 WHERE id=$2', [side.ids.branchId, side.ids.eventId]);
    await f.db.query('UPDATE content_reports SET reporter_user_id=$1 WHERE event_id=$2', [f.accounts.b.id, side.ids.eventId]);
    await f.db.query('UPDATE chat_message_reports SET reporter_id=$1 WHERE message_id=$2', [f.accounts.b.id, side.ids.messageId]);
    try {
      // The app up to version 82 says "on the admin website", which does not let this person in.
      expect((await kindsFor('M')).filter(k => k.startsWith('EVENT') || k === 'CHAT_MESSAGE')).toEqual([]);
      const items = (await as('M', 'get', '/me/open-reports?phone=1').expect(200)).body.items as Array<{ kind: string; reviewId: string }>;
      const decided = items.filter(i => ['EVENT', 'EVENT_PHOTO', 'CHAT_MESSAGE'].includes(i.kind));
      // A moderator of this (not the first) family decides no chat message, and is told of none.
      expect(decided.map(i => i.kind).sort()).toEqual(['EVENT', 'EVENT_PHOTO']);
      const chat = (await f.db.query<{ id: string }>('SELECT id FROM chat_message_reports WHERE message_id=$1', [side.ids.messageId])).rows[0].id;
      await as('M', 'post', `/chat/reports/${chat}/resolve`, { decision: 'DISMISSED', note: 'Fictional note' }).expect(403);
      for (const item of decided) {
        await as('M', 'post', `/calendar/content-reports/${item.reviewId}/resolve`, { decision: 'DISMISSED', notes: 'Fictional note' })
          .expect(201);
      }
      const left = (await as('M', 'get', '/me/open-reports?phone=1').expect(200)).body.items as Array<{ kind: string }>;
      expect(left.filter(i => ['EVENT', 'EVENT_PHOTO', 'CHAT_MESSAGE'].includes(i.kind))).toEqual([]);
    } finally {
      await f.db.query("UPDATE content_reports SET status='OPEN',reviewed_by=NULL,reviewed_at=NULL,review_notes=NULL,reporter_user_id=$1 WHERE event_id=$2", [f.accounts.M.id, side.ids.eventId]);
      await f.db.query('UPDATE chat_message_reports SET reporter_id=$1 WHERE message_id=$2', [f.accounts.M.id, side.ids.messageId]);
      await f.db.query('UPDATE calendar_events SET branch_id=NULL WHERE id=$1', [side.ids.eventId]);
      await f.db.query("DELETE FROM user_roles WHERE user_id=$1 AND role<>'VERIFIED_MEMBER'", [f.accounts.M.id]);
    }
  });

  it('lists a chat message for a family admin whom the website does not let in, and takes their answer', async () => {
    const side = f.sides[0];
    const removed = (await f.db.query<{ branch_id: string }>(
      "DELETE FROM user_roles WHERE user_id=$1 AND role='BRANCH_ADMIN' RETURNING branch_id", [f.accounts.admin.id])).rows[0].branch_id;
    try {
      expect(await kindsFor('admin')).not.toContain('CHAT_MESSAGE');
      const items = (await as('admin', 'get', '/me/open-reports?phone=1').expect(200)).body.items as Array<{ kind: string; reviewId: string }>;
      const chat = items.find(i => i.kind === 'CHAT_MESSAGE');
      expect(chat).toBeDefined();
      await as('admin', 'post', `/chat/reports/${chat!.reviewId}/resolve`, { decision: 'DISMISSED', note: 'Fictional note' }).expect(201);
    } finally {
      await f.db.query("UPDATE chat_message_reports SET status='OPEN',resolved_by=NULL,resolved_at=NULL,resolution_note=NULL WHERE message_id=$1", [side.ids.messageId]);
      await f.db.query("INSERT INTO user_roles(user_id,role,branch_id,family_grant) VALUES($1,'BRANCH_ADMIN',$2,TRUE)", [f.accounts.admin.id, removed]);
    }
  });

  it('reads one content case by a report id: the same thing only, without the reader\'s own report', async () => {
    const side = f.sides[0];
    const first = (await f.db.query<{ id: string }>("SELECT id FROM content_reports WHERE event_id=$1 AND target_type='EVENT'", [side.ids.eventId])).rows[0].id;
    const mine = (await f.db.query<{ id: string }>(
      "INSERT INTO content_reports(target_type,target_id,event_id,reporter_user_id,reason) VALUES('EVENT',$1,$1,$2,'Fictional own') RETURNING id",
      [side.ids.eventId, f.accounts.admin.id])).rows[0].id;
    try {
      const items = (await as('admin', 'get', `/calendar/content-reports?status=ALL&id=${first}`).expect(200)).body.items;
      expect(items).toHaveLength(1);
      expect(items[0]).toMatchObject({ id: first, targetType: 'EVENT', targetId: side.ids.eventId, ownContent: false });
      expect(JSON.stringify(items)).not.toContain(f.accounts.M.id);
      // The list without an id is as it was.
      const all = (await as('admin', 'get', '/calendar/content-reports?status=ALL').expect(200)).body.items;
      expect(all.map((i: { id: string }) => i.id)).toEqual(expect.arrayContaining([first, mine]));
      expect(all[0]).not.toHaveProperty('ownContent');
      // Another family's report, a member, and no id: nothing.
      const other = (await f.db.query<{ id: string }>("SELECT id FROM content_reports WHERE event_id=$1 AND target_type='EVENT'", [f.sides[1].ids.eventId])).rows[0].id;
      expect((await as('admin', 'get', `/calendar/content-reports?status=ALL&id=${other}`).expect(200)).body.items).toEqual([]);
      await as('a', 'get', `/calendar/content-reports?status=ALL&id=${first}`).expect(403);
      await as('admin', 'get', '/calendar/content-reports?status=ALL&id=nonsense').expect(400);
    } finally {
      await f.db.query('DELETE FROM content_reports WHERE id=$1', [mine]);
    }
  });

  it('reads one chat case by a report id: that message, its sender and kind of chat, nothing around it', async () => {
    const side = f.sides[0];
    const report = (await f.db.query<{ id: string }>('SELECT id FROM chat_message_reports WHERE message_id=$1', [side.ids.messageId])).rows[0].id;
    const around = (await f.db.query<{ id: string }>(
      "INSERT INTO chat_messages(conversation_id,sender_id,message_text,sequence) SELECT conversation_id,sender_id,'Fictional talk around',sequence+1 FROM chat_messages WHERE id=$1 RETURNING id",
      [side.ids.messageId])).rows[0].id;
    const second = (await f.db.query<{ id: string }>(
      "INSERT INTO chat_message_reports(message_id,reporter_id,reason) VALUES($1,$2,'Fictional other message') RETURNING id", [around, f.accounts.M.id])).rows[0].id;
    try {
      const rows = (await as('admin', 'get', `/chat/reports?id=${report}`).expect(200)).body;
      expect(rows).toHaveLength(1);
      expect(rows[0]).toMatchObject({ id: report, messageId: side.ids.messageId, chatType: 'GROUP', ownMessage: false, isDeleted: false });
      expect(rows[0]).toHaveProperty('senderNameEnglish');
      const wire = JSON.stringify(rows);
      expect(wire).not.toContain('Fictional talk around');
      for (const account of [f.accounts.a.id, f.accounts.M.id]) expect(wire).not.toContain(account);
      await as('a', 'get', `/chat/reports?id=${report}`).expect(403);
      const foreign = (await f.db.query<{ id: string }>('SELECT id FROM chat_message_reports WHERE message_id=$1', [f.sides[1].ids.messageId])).rows[0].id;
      expect((await as('admin', 'get', `/chat/reports?id=${foreign}`).expect(200)).body).toEqual([]);
    } finally {
      await f.db.query('DELETE FROM chat_message_reports WHERE id=$1', [second]);
      await f.db.query('DELETE FROM chat_messages WHERE id=$1', [around]);
    }
  });
  it('suspended and removed accounts cannot read metadata', async () => {
    expect([401,403]).toContain((await get('suspended',f.sides[0].family)).status);
    await f.db.query('UPDATE user_accounts SET deleted_at=now(),is_active=false WHERE id=$1',[f.accounts.a.id]);
    expect([401,403]).toContain((await get('a',f.sides[0].family)).status);
  });
});
