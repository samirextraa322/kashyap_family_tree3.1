import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { Role } from '@kashyap/contracts';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';

/**
 * FIX-106 F4: "keep" (?keep=1) is refused once the thing is gone, and closing only the report stays possible, with
 * the request installed apps and the portal send. Every name is made up.
 */
describe('Keeping something that was removed meanwhile (PostgreSQL)', () => {
  let f: FamilyFixture;
  let token: string;
  let family: string, sender: string, reporter: string, other: string;
  const q = async (sql: string, values: unknown[] = []) => (await f.db.query<{ id: string }>(sql, values)).rows[0]?.id;

  beforeAll(async () => {
    f = await familyFixture('fix_106_keep_removed');
    family = await q('SELECT family_id AS id FROM branches WHERE id=$1', [f.branchId]);
    const main = await f.account(null, Role.SUPER_ADMIN);
    await f.link(main, await f.person('Mainadmin Madeup'));
    token = await f.token(main);
    sender = (await f.member('Sender Madeup')).userId;
    reporter = (await f.member('Reporter Madeup')).userId;
    other = (await f.member('Second Madeup')).userId;
  }, 180000);
  afterAll(async () => { await f?.close(); });

  const post = (url: string, body: object) =>
    request(f.app.getHttpServer()).post(url).set('Authorization', `Bearer ${token}`).send(body);
  const statusOf = async (table: string, id: string) =>
    (await f.db.query<{ status: string }>(`SELECT status FROM ${table} WHERE id=$1`, [id])).rows[0].status;

  it('a message: keep is refused with its own code, the report alone can still be closed', async () => {
    const chat = await q(`INSERT INTO chat_conversations(created_by,title,family_id,conversation_type,is_group)
      VALUES($1,'Made-up group',$2,'GROUP',true) RETURNING id`, [sender, family]);
    const message = await q("INSERT INTO chat_messages(conversation_id,sender_id,message_text) VALUES($1,$2,'Made-up words') RETURNING id", [chat, sender]);
    const report = (by: string) => q("INSERT INTO chat_message_reports(message_id,reporter_id,reason) VALUES($1,$2,'Made-up complaint') RETURNING id", [message, by]);
    const first = await report(reporter);
    const second = await report(other);
    const url = (id: string, keep = '') => `/chat/reports/${id}/resolve${keep}`;

    await post(url(first), { decision: 'REMOVED', note: 'Looked at it' }).expect(201);
    const refused = await post(url(second, '?keep=1'), { decision: 'DISMISSED', note: 'Looked at it' }).expect(409);
    expect(refused.body.errorCode).toBe('CONTENT_ALREADY_REMOVED');
    expect(await statusOf('chat_message_reports', second)).toBe('OPEN');
    // As the portal's "Dismiss report" and an installed app's "Close the report" send it.
    await post(url(second), { decision: 'DISMISSED', note: 'Looked at it' }).expect(201);
  });

  const event = (state = 'ACTIVE') => q(`INSERT INTO calendar_events(title,event_type,starts_at,host_user_id,branch_id,family_id,audience_scope,lifecycle_state)
    VALUES('Made-up gathering','GENERAL_EVENT',NOW()+INTERVAL '20 days',$1,$2,$3,'COMMUNITY',$4) RETURNING id`, [sender, f.branchId, family, state]);
  const contentReport = (kind: string, target: string, eventId: string) => q(`INSERT INTO content_reports(target_type,target_id,event_id,reporter_user_id,reason)
    VALUES($1,$2,$3,$4,'Made-up complaint') RETURNING id`, [kind, target, eventId, reporter]);
  const url = (id: string, keep = '') => `/calendar/content-reports/${id}/resolve${keep}`;

  const refusedThenClosed = async (id: string) => {
    const refused = await post(url(id, '?keep=1'), { decision: 'DISMISSED' }).expect(409);
    expect(refused.body.errorCode).toBe('CONTENT_ALREADY_REMOVED');
    expect(await statusOf('content_reports', id)).toBe('OPEN');
  };

  it('a cancelled event: keep is refused, closing the report is not', async () => {
    const id = await event('CANCELLED');
    const report = await contentReport('EVENT', id, id);
    await refusedThenClosed(report);
    await post(url(report), { decision: 'ACTIONED' }).expect(201);
  });

  it('a removed photo: keep is refused, the portal can still dismiss', async () => {
    const id = await event();
    const asset = await q(`INSERT INTO media_assets(uploader_user_id,storage_key,bucket,file_name,mime_type,byte_size,sha256_checksum,is_private,quarantine_status,retention_status)
      VALUES($1,$2,'private-events','fictional.png','image/png',100,repeat('b',64),TRUE,'CLEAN','ACTIVE') RETURNING id`, [sender, randomUUID()]);
    const photo = await q(`INSERT INTO calendar_event_photos(event_id,asset_id,uploader_user_id,client_upload_id,removed_at)
      VALUES($1,$2,$3,$4,NOW()) RETURNING id`, [id, asset, sender, randomUUID()]);
    const report = await contentReport('EVENT_PHOTO', photo, id);
    await refusedThenClosed(report);
    await post(url(report), { decision: 'DISMISSED' }).expect(201);
  });

  it('what is still there is kept as before', async () => {
    const id = await event();
    await post(url(await contentReport('EVENT', id, id), '?keep=1'), { decision: 'DISMISSED' }).expect(201);
  });
});
