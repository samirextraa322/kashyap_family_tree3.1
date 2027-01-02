import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { Role } from '@kashyap/contracts';
import { ContentReportsService } from '../src/modules/calendar/content-reports.service';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';

/**
 * TRIPS-103 A: a decision about a report stands behind the walls of the list that shows it. Made-up people only:
 * a private branch (its first ancestor, and one person below them who is hidden) and a second family.
 * The HTTP tests go through the route wall (family-wall.ts); the service tests ask the rule itself.
 */
describe('Report decisions stand behind the walls of their lists (PostgreSQL)', () => {
  let f: FamilyFixture;
  type Who = { id: string; token: string };
  let admin: Who, main: Who;
  let hidden: string, plain: string, reporter: string, foreign: string;
  let family: string, otherFamily: string, otherBranch: string;

  const q = async (sql: string, values: unknown[] = []) => (await f.db.query<{ id: string }>(sql, values)).rows[0]?.id;

  beforeAll(async () => {
    f = await familyFixture('report_decision_walls');
    family = await q('SELECT family_id AS id FROM branches WHERE id=$1', [f.branchId]);
    const signedIn = async (name: string, role: Role): Promise<Who> => {
      const id = await f.account(null, role);
      await f.link(id, await f.person(name));
      return { id, token: await f.token(id) };
    };
    admin = await signedIn('Branchadmin Madeup', Role.BRANCH_ADMIN);
    main = await signedIn('Mainadmin Madeup', Role.SUPER_ADMIN);
    plain = (await f.member('Plain Madeup')).userId;
    reporter = (await f.member('Reporter Madeup')).userId;

    const root = await f.person('Root Madeup');
    const child = await f.member('Hidden Madeup');
    hidden = child.userId;
    await f.parent(root, child.personId);
    const branch = await q("INSERT INTO family_branches(family_id,name_english,is_private) VALUES($1,'Made-up private branch',true) RETURNING id", [family]);
    await f.db.query('INSERT INTO family_branch_roots(person_id,branch_id,family_id,is_first) VALUES($1,$2,$3,true)', [root, branch, family]);

    otherFamily = await q("INSERT INTO families(name_english,name_nepali) VALUES('Made-up other family','काल्पनिक') RETURNING id");
    otherBranch = await q("INSERT INTO branches(code,name_english,name_nepali,family_id) VALUES('B-OTHER','Made-up other branch','काल्पनिक',$1) RETURNING id", [otherFamily]);
    foreign = await f.account(null, Role.REGISTERED_USER);
    const person = await q(`INSERT INTO persons(family_id,branch_id,gender,living_status,birth_date_ad)
      VALUES($1,$2,'MALE','LIVING','1980-01-01') RETURNING id`, [otherFamily, otherBranch]);
    await f.link(foreign, person);
    await f.db.query('INSERT INTO family_memberships(account_id,family_id,person_id) VALUES($1,$2,$3) ON CONFLICT DO NOTHING', [foreign, otherFamily, person]);
  }, 180000);
  afterAll(async () => { await f?.close(); });

  const get = (who: Who, url: string) => request(f.app.getHttpServer()).get(url).set('Authorization', `Bearer ${who.token}`);
  const post = (who: Who, url: string, body: object) =>
    request(f.app.getHttpServer()).post(url).set('Authorization', `Bearer ${who.token}`).send(body);

  const eventReport = async (host: string, title: string, familyId = family, branchId = f.branchId) => {
    const event = await q(`INSERT INTO calendar_events(title,event_type,starts_at,host_user_id,branch_id,family_id,audience_scope)
      VALUES($1,'GENERAL_EVENT',NOW()+INTERVAL '20 days',$2,$3,$4,'COMMUNITY') RETURNING id`, [title, host, branchId, familyId]);
    return q(`INSERT INTO content_reports(target_type,target_id,event_id,reporter_user_id,reason)
      VALUES('EVENT',$1,$1,$2,'Made-up complaint') RETURNING id`, [event, reporter]);
  };
  const statusOf = async (table: string, id: string) =>
    (await f.db.query<{ status: string }>(`SELECT status FROM ${table} WHERE id=$1`, [id])).rows[0].status;
  const listed = async (who: Who) => (await get(who, '/calendar/content-reports?status=ALL').expect(200))
    .body.items.map((i: { id: string }) => i.id) as string[];
  const resolve = (who: Who, id: string) => post(who, `/calendar/content-reports/${id}/resolve`, { decision: 'DISMISSED' });
  const asService = (who: Who, role: Role) => ({ id: who.id, roles: [role], roleAssignments: [{ role, branchId: f.branchId }],
    branchIds: [f.branchId], phoneNumber: '', sessionId: '' }) as never as Parameters<ContentReportsService['resolveReport']>[1];

  describe('events and photos', () => {
    let behind: string, away: string, near: string;
    beforeAll(async () => {
      near = await eventReport(plain, 'Made-up open gathering');
      behind = await eventReport(hidden, 'Made-up gathering behind the wall');
      away = await eventReport(foreign, 'Made-up gathering elsewhere', otherFamily, otherBranch);
    });

    it('the list does not show a reviewer a host a private branch hides from them; the main admin keeps theirs', async () => {
      expect(await listed(admin)).toEqual([near]);
      expect((await listed(main)).sort()).toEqual([near, behind].sort());
    });

    it('the route answers a report outside the walls as one that does not exist', async () => {
      const none = (await resolve(admin, randomUUID()).expect(404)).body.message;
      for (const [who, id] of [[admin, behind], [admin, away], [main, away], [main, behind]] as const) {
        expect((await resolve(who, id).expect(404)).body.message).toBe(none);
        expect(await statusOf('content_reports', id)).toBe('OPEN');
      }
    });

    it('the decision itself holds the walls, without the route wall before it', async () => {
      const reports = f.moduleRef.get(ContentReportsService, { strict: false });
      for (const [who, role, id] of [[admin, Role.BRANCH_ADMIN, behind], [main, Role.SUPER_ADMIN, away], [main, Role.SUPER_ADMIN, behind]] as const) {
        await expect(reports.resolveReport(id, asService(who, role), { decision: 'DISMISSED' }))
          .rejects.toMatchObject({ status: 404, message: 'Report not found' });
        expect(await statusOf('content_reports', id)).toBe('OPEN');
      }
    });

    it('what is inside the walls is still decided, by a branch admin and by the main admin', async () => {
      await resolve(admin, near).expect(201);
      await resolve(main, await eventReport(plain, 'Made-up second gathering')).expect(201);
    });
  });

  describe('chat messages', () => {
    const chatReport = async (sender: string, familyId: string, status: string) => {
      const chat = await q(`INSERT INTO chat_conversations(created_by,title,family_id,conversation_type,is_group)
        VALUES($1,'Made-up group',$2,'GROUP',true) RETURNING id`, [sender, familyId]);
      const message = await q("INSERT INTO chat_messages(conversation_id,sender_id,message_text) VALUES($1,$2,'Made-up words') RETURNING id", [chat, sender]);
      const done = status !== 'OPEN';
      return q(`INSERT INTO chat_message_reports(message_id,reporter_id,reason,status,resolved_by,resolved_at,resolution_note)
        VALUES($1,$2,'Made-up complaint',$3,$4,$5,$6) RETURNING id`,
        [message, reporter, status, done ? admin.id : null, done ? new Date() : null, done ? 'Looked at it' : null]);
    };
    const decide = (who: Who, id: string) => post(who, `/chat/reports/${id}/resolve`, { decision: 'DISMISSED', note: 'Looked at it' });

    it('an already decided report outside the walls does not say that it exists', async () => {
      const none = (await decide(main, randomUUID()).expect(404)).body.message;
      for (const [sender, familyId] of [[hidden, family], [foreign, otherFamily]]) {
        for (const status of ['OPEN', 'DISMISSED']) {
          const id = await chatReport(sender, familyId, status);
          expect((await decide(main, id).expect(404)).body.message).toBe(none);
        }
      }
    });

    it('inside the walls it is decided once', async () => {
      const id = await chatReport(plain, family, 'OPEN');
      await decide(main, id).expect(201);
      await decide(main, id).expect(409);
    });
  });

  describe('comments and posts', () => {
    const newPost = (author: string, status = 'PUBLISHED') => q(`INSERT INTO community_posts(author_user_id,family_id,branch_id,title,content,category,status,audience)
      VALUES($1,$2,$3,'Made-up post','Made-up content','DISCUSSION',$4,'EVERYONE') RETURNING id`, [author, family, f.branchId, status]);
    const comment = async (postId: string, author: string, words: string) => {
      const id = await q('INSERT INTO community_comments(post_id,author_user_id,content) VALUES($1,$2,$3) RETURNING id', [postId, author, words]);
      return (await f.db.query<{ sequence: string }>(`INSERT INTO community_comment_reports(comment_id,reporter_user_id,category,reason)
        VALUES($1,$2,'OTHER','Made-up complaint') RETURNING sequence::text`, [id, reporter])).rows[0].sequence;
    };
    const review = (who: Who, postId: string, sequence: string) =>
      post(who, `/community/posts/${postId}/comment-reports/${sequence}/review`, { decision: 'KEEP', notes: 'Looked at it' });
    const cases = async (who: Who, postId: string) =>
      (await get(who, `/community/posts/${postId}/comment-reports`).expect(200)).body.items.map((i: { content: string }) => i.content);

    it('a comment by somebody hidden is neither listed for a branch admin nor decided by them; the main admin keeps it', async () => {
      const postId = await newPost(plain);
      const open = await comment(postId, plain, 'Made-up open comment');
      const behind = await comment(postId, hidden, 'Made-up comment behind the wall');
      expect(await cases(admin, postId)).toEqual(['Made-up open comment']);
      const none = (await review(admin, postId, '999999').expect(404)).body.message;
      expect((await review(admin, postId, behind).expect(404)).body.message).toBe(none);
      await review(admin, postId, open).expect(201);
      expect((await cases(main, postId)).sort()).toEqual(['Made-up comment behind the wall', 'Made-up open comment']);
      await review(main, postId, behind).expect(201);
    });

    it('a post by somebody hidden is not moderated by a branch admin', async () => {
      const postId = await newPost(hidden, 'PENDING');
      await post(admin, `/community/posts/${postId}/moderate`, { decision: 'PUBLISHED', notes: 'Looked at it', version: 1 }).expect(404);
      await get(admin, `/community/posts/${postId}/reports`).expect(404);
    });
  });
});
