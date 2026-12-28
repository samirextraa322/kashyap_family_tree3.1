import * as request from 'supertest';
import { twoFamilyFixture, TwoFamilyFixture } from './support/two-family-fixture';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { runFamilyJob } from '../src/common/family/family-job';
import { requestPlace, runFamilyRequest, setRequestPlace } from '../src/common/family/request-place';
import { readFamilyContext } from '../src/modules/auth/family-context';
import { lockContentActor } from '../src/common/family/content-actor';
import { privacyRollback } from './support/privacy-rollback';

describe('T01/T09/T11 list, total, unread and search neighbours', () => {
  let f: TwoFamilyFixture;
  beforeAll(async () => { f = await twoFamilyFixture('privacy_neighbours'); }, 60000);
  afterAll(async () => { await f?.close(); });
  const call = (side: number, path: string, method: 'get' | 'post' = 'get', account = 'M') =>
    request(f.app.getHttpServer())[method](path).set('Authorization', `Bearer ${f.accounts[account].token}`)
      .set('x-family-id', f.sides[side].family);

  it.each([0, 1])('T02 ordinary branch assignment stays local and grants no foreign or admin authority (%i)', async side => {
    const local = f.sides[side], foreign = f.sides[1 - side];
    const profile = await call(side, '/profile/me').expect(200);
    expect(profile.body.roleAssignments).toContainEqual({ role: 'VERIFIED_MEMBER', branchId: local.ids.branchId });
    expect(profile.text).not.toContain(foreign.ids.branchId);
    const body = { title: 'Fictional local branch post', content: 'Fictional words', category: 'DISCUSSION', branchId: local.ids.branchId };
    await request(f.app.getHttpServer()).post('/community/posts').set('Authorization', `Bearer ${f.accounts.M.token}`)
      .set('x-family-id', local.family).send(body).expect(201);
    await request(f.app.getHttpServer()).post('/community/posts').set('Authorization', `Bearer ${f.accounts.M.token}`)
      .set('x-family-id', local.family).send({ ...body, branchId: foreign.ids.branchId }).expect(403);
    await call(side, '/genealogy/export?format=json').expect(403);
  });

  it.each([0, 1])('T02/T15 removed ordinary branch assignment cannot survive authentication (%i)', async side => {
    await privacyRollback(f, () => runFamilyRequest(async () => {
      const local = f.sides[side];
      const place = await readFamilyContext(f.db, f.accounts.M.id, { headers: { 'x-family-id': local.family } });
      if (!place) throw new Error('Fictional membership unavailable');
      setRequestPlace(place);
      await f.db.transaction(tx => lockContentActor(tx));
      await f.db.query("DELETE FROM user_roles WHERE user_id=$1 AND branch_id=$2 AND role='VERIFIED_MEMBER'", [f.accounts.M.id, local.ids.branchId]);
      await expect(f.db.transaction(tx => lockContentActor(tx))).rejects.toThrow('Content unavailable');
    }));
  });

  it.each([0, 1])('T01/T09 other-family volume cannot affect local totals, badges, pages or searches (%i)', async side => {
    const local = f.sides[side], foreign = f.sides[1 - side];
    const needle = side ? 'Pomegranate' : 'Heliotrope';
    await f.db.query('UPDATE person_names SET first_name=$2,last_name=$2,full_name=$2 WHERE person_id=$1', [foreign.ids.unclaimed, needle]);
    const paths = ['/genealogy/search?query=ONLY&limit=1', '/genealogy/search?query=' + needle,
      '/community/posts?q=ONLY&limit=1', '/community/posts?q=' + foreign.marker,
      '/calendar/browse?q=' + foreign.marker, '/notifications?limit=1', '/chat/conversations'];
    const before = [];
    for (const path of paths) {
      const result = await call(side, path).expect(200);
      expect(result.text.replace(f.accountDirect.text, '[own personal message]')).not.toContain(foreign.marker + '-');
      before.push(result.body as unknown);
    }
    // Skew the foreign volume; neither totals nor the presence of next pages may reveal it.
    await f.db.query(`INSERT INTO community_posts(author_user_id,family_id,title,content,category,status,audience)
      SELECT $1,$2,$3::text,$3::text,'DISCUSSION','PUBLISHED','EVERYONE' FROM generate_series(1,7)`,
    [foreign.ids.userId, foreign.family, foreign.marker + '-extra']);
    await f.db.query(`INSERT INTO chat_messages(conversation_id,sender_id,message_text)
      SELECT $1,$2,$3 FROM generate_series(1,7)`, [foreign.ids.conversationId, foreign.ids.userId, foreign.marker + '-extra']);
    await f.db.query(`WITH source AS (INSERT INTO audit_outbox(action,entity_type,entity_id,family_id)
      VALUES('NOTIFICATION_BROADCAST_CREATED','NOTIFICATION_BROADCAST',$1,$4) RETURNING id)
      INSERT INTO notification_inbox(outbox_id,recipient_user_id,category,action,message,destination,family_id)
      SELECT id,$2,'BROADCAST','NOTIFICATION_BROADCAST_CREATED',$3,'/broadcasts',$4 FROM source`,
    [foreign.ids.broadcastId, f.accounts.M.id, foreign.marker + '-extra', foreign.family]);
    for (const [index, path] of paths.entries()) expect((await call(side, path).expect(200)).body).toEqual(before[index]);
    const search = await call(side, '/genealogy/search?query=' + needle).expect(200);
    expect(search.body.total).toBe(0); expect(search.body.items).toEqual([]);
    const chats = await call(side, '/chat/conversations').expect(200);
    expect(chats.body.find((c: { id: string }) => c.id === local.ids.conversationId).unreadCount).toBeGreaterThan(0);
    expect(chats.body.some((c: { id: string }) => c.id === foreign.ids.conversationId)).toBe(false);
  });

  it.each([0, 1])('T09 read-all changes only the selected badge and rows (%i)', async side => {
    await f.db.query('UPDATE notification_inbox SET read_at=NULL WHERE recipient_user_id=$1', [f.accounts.M.id]);
    const local = await call(side, '/notifications').expect(200);
    const foreign = await call(1 - side, '/notifications').expect(200);
    expect(local.body.unreadCount).toBeGreaterThan(0); expect(foreign.body.unreadCount).toBeGreaterThan(0);
    await call(side, '/notifications/read-all', 'post').expect(201);
    expect((await call(side, '/notifications').expect(200)).body.unreadCount).toBe(0);
    expect((await call(1 - side, '/notifications').expect(200)).body).toEqual(foreign.body);
  });

  it.each([0, 1])('T11 local administrator export cannot disclose another place (%i)', async side => {
    await f.db.query("UPDATE family_memberships SET role='ADMIN' WHERE account_id=$1", [f.accounts.M.id]);
    await f.db.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'BRANCH_ADMIN',$2) ON CONFLICT DO NOTHING", [f.accounts.M.id, f.sides[side].ids.branchId]);
    const result = await call(side, '/genealogy/export?format=json').expect(200);
    expect(result.text).toContain(f.sides[side].ids.M);
    expect(result.text).not.toContain(f.sides[1 - side].marker);
    expect(result.text).not.toContain(f.sides[1 - side].family);
    // Other members cannot discover the shared account's second place through person detail.
    const detail = await call(side, '/genealogy/people/' + f.sides[side].ids.M, 'get', side ? 'b' : 'a').expect(200);
    expect(detail.text).not.toContain(f.sides[1 - side].family);
    expect(detail.text).not.toContain(f.sides[1 - side].ids.M);
  });

  it.each([0, 1])('T09 worker reloads source family despite stale input and another ambient job (%i)', async side => {
    const local = f.sides[side], foreign = f.sides[1 - side];
    // A stale recipient snapshot deliberately includes somebody with no place in the source family.
    await f.db.query('INSERT INTO notification_broadcast_recipients(broadcast_id,user_id) VALUES($1,$2) ON CONFLICT DO NOTHING',
      [local.ids.broadcastId, foreign.ids.userId]);
    const outbox = (await f.db.query<{ id: string; action: string; entity_id: string; entity_type: string }>(
      `INSERT INTO audit_outbox(action,entity_type,entity_id,family_id)
       VALUES('NOTIFICATION_BROADCAST_CREATED','NOTIFICATION_BROADCAST',$1,$2) RETURNING *`,
      [local.ids.broadcastId, local.family])).rows[0];
    const dispatcher = f.app.get(NotificationDispatcherService);
    const gateway = dispatcher as unknown as { deliverNotification: () => Promise<{ status: string }> };
    // Stop at the external provider boundary; real source, recipient, inbox and outbox SQL runs.
    const provider = jest.spyOn(gateway, 'deliverNotification').mockResolvedValue({ status: 'SKIPPED' });
    try {
      await runFamilyJob(foreign.family, async () => {
        await dispatcher.processRecord({ ...outbox, family_id: foreign.family, family_name: foreign.marker });
        expect(requestPlace()?.familyId).toBe(foreign.family);
      });
      expect(requestPlace()).toBeUndefined();
      const rows = (await f.db.query<{ recipient_user_id: string; payload: { familyId: string; familyName: string; message: string } }>(
        'SELECT recipient_user_id,payload FROM notification_dispatches WHERE outbox_id=$1', [outbox.id])).rows;
      expect(rows.length).toBeGreaterThan(0);
      expect(rows.some(row => row.recipient_user_id === f.accounts.M.id)).toBe(true);
      for (const row of rows) {
        expect(row.recipient_user_id).not.toBe(foreign.ids.userId);
        expect(row.payload.familyId).toBe(local.family);
        expect(row.payload.familyName).toBe(local.marker + '-family');
        expect(row.payload.message).not.toContain(foreign.marker);
      }
    } finally { provider.mockRestore(); }
  });
});
