import { Role } from '@kashyap/contracts';
import { randomUUID } from 'crypto';
import * as supertest from 'supertest';
import { WebSocket } from 'ws';
import { ChatBreakGlassService } from '../src/modules/chat/chat-break-glass.service';
import { ChatService } from '../src/modules/chat/chat.service';
import { CommunityService } from '../src/modules/community/community.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// SECURITY-31 M6 to M9, L2, L3. Fictional people only.
describe('SECURITY-31 chat, community and audit (PostgreSQL)', () => {
  let f: FamilyFixture;
  let chat: ChatService;
  let breakGlass: ChatBreakGlassService;
  let community: CommunityService;

  beforeAll(async () => {
    f = await familyFixture('security_31_chat');
    chat = f.moduleRef.get(ChatService, { strict: false });
    breakGlass = f.moduleRef.get(ChatBreakGlassService, { strict: false });
    community = f.moduleRef.get(CommunityService, { strict: false });
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  const user = (m: Member | { userId: string; personId?: string }, role = Role.VERIFIED_MEMBER) =>
    ({ id: m.userId, personId: m.personId, roles: [role], roleAssignments: [{ role, branchId: f.branchId }], branchIds: [f.branchId] }) as never as
      Parameters<ChatService['messages']>[1];
  const conversation = async (type: 'DIRECT' | 'GROUP', people: Member[]) => {
    const key = type === 'DIRECT' ? people.map((p) => p.userId).sort().join(':') : null;
    const id = (await f.db.query(
      `INSERT INTO chat_conversations (conversation_type, direct_key, is_group, created_by, title)
       VALUES ($1, $2, $3, $4, 'Fictional talk') RETURNING id`, [type, key, type === 'GROUP', people[0].userId])).rows[0].id as string;
    for (const p of people) await f.db.query('INSERT INTO chat_participants (conversation_id, user_id) VALUES ($1, $2)', [id, p.userId]);
    return id;
  };

  it('M7: across a block, no read receipts and no typing', async () => {
    const a = await f.member('Writing Member');
    const b = await f.member('Blocking Member');
    const id = await conversation('DIRECT', [a, b]);
    await chat.send(id, user(a), { content: 'Fictional words', clientMessageId: randomUUID() });
    await f.db.query('UPDATE chat_participants SET last_read_sequence = 100 WHERE conversation_id = $1 AND user_id = $2', [id, b.userId]);
    expect((await chat.messages(id, user(a)))[0].readByUserIds).toContain(b.userId);
    await f.db.query('INSERT INTO chat_blocks (blocker_id, blocked_id) VALUES ($1, $2)', [b.userId, a.userId]);
    const seen = (await chat.messages(id, user(a)))[0];
    expect(seen.readByUserIds).not.toContain(b.userId);
    expect(seen.deliveredToUserIds).not.toContain(b.userId);
    // Read through a cast so this file also runs against the code before the fix.
    const mayShow = () => (chat as unknown as { mayShowTyping(c: string, u: unknown): Promise<boolean> }).mayShowTyping(id, user(a));
    expect(await mayShow()).toBe(false);
    await f.db.query('DELETE FROM chat_blocks WHERE blocker_id = $1', [b.userId]);
    expect(await mayShow()).toBe(true);
  });

  it('M8: the member list of a group does not name a child to others', async () => {
    const adult = await f.member('Grown Member');
    const child = await f.member('Hiddenname Child', { birth: `${new Date().getUTCFullYear() - 14}-01-01` });
    const id = await conversation('GROUP', [adult, child]);
    const seen = await chat.info(id, user(adult));
    expect(JSON.stringify(seen.members)).not.toContain('Hiddenname');
    expect(seen.members).toHaveLength(2);
  });

  it('M6: a participant is not told about, and cannot use, a request to read their own conversation', async () => {
    const a = await f.member('First Talker');
    const b = await f.member('Second Talker');
    const admin = await f.member('Admin Talker');
    const other = await f.account(null, Role.SUPER_ADMIN);
    const id = await conversation('DIRECT', [a, admin]);
    const request = (await f.db.query(
      `INSERT INTO chat_break_glass_requests (conversation_id, requested_by, reason_code, reason, status, from_sequence, to_sequence, approved_by, approved_at, expires_at)
       VALUES ($1, $2, 'SAFETY_EMERGENCY', 'Fictional reason', 'approved', 0, 100, $3, NOW(), NOW() + INTERVAL '1 hour') RETURNING id`,
      [id, admin.userId, other])).rows[0].id;
    expect(b.userId).toBeDefined();
    const list = await breakGlass.list(user(admin, Role.SUPER_ADMIN));
    expect(JSON.stringify(list)).not.toContain(request);
    await expect(breakGlass.readMessages(user(admin, Role.SUPER_ADMIN), request)).rejects.toMatchObject({ status: expect.any(Number) });
    expect(JSON.stringify(await breakGlass.list(user({ userId: other }, Role.SUPER_ADMIN)))).toContain(request);
  });

  it('M9: one address cannot hold more than twenty sockets that have not signed in', async () => {
    const server = f.app.getHttpServer();
    if (!server.listening) await f.app.listen(0);
    const url = `ws://127.0.0.1:${server.address().port}/chat/socket`;
    const sockets: WebSocket[] = [];
    const open = () => new Promise<string>((done) => {
      const ws = new WebSocket(url);
      sockets.push(ws);
      ws.once('open', () => done('open'));
      ws.once('unexpected-response', (_req, res) => done(String(res.statusCode)));
      ws.on('error', () => done('error'));
    });
    try {
      for (let i = 0; i < 20; i++) expect(await open()).toBe('open');
      expect(await open()).toBe('429');
    } finally {
      for (const ws of sockets) ws.terminate();
    }
  }, 30000);

  it('L2: a moderator is not told their own post was reported, and does not decide a post they reported', async () => {
    const author = await f.member('Posting Moderator');
    const reporter = await f.member('Reporting Moderator');
    for (const m of [author, reporter]) {
      await f.db.query("INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, 'BRANCH_ADMIN', $2)", [m.userId, f.branchId]);
    }
    const id = (await f.db.query(
      `INSERT INTO community_posts (author_user_id, title, content, category, branch_id, status)
       VALUES ($1, 'Fictional post', 'Fictional words', 'DISCUSSION', $2, 'PUBLISHED') RETURNING id`, [author.userId, f.branchId])).rows[0].id;
    await f.db.query("INSERT INTO community_reports (post_id, reporter_user_id, reason) VALUES ($1, $2, 'Fictional complaint')", [id, reporter.userId]);
    const mine = await community.feedPosts(user(author, Role.BRANCH_ADMIN), { id } as never);
    expect(mine.items[0].reportsCount).toBeUndefined();
    const queue = await community.feedPosts(user(author, Role.BRANCH_ADMIN), { queue: true } as never);
    expect(queue.items.map((p) => p.id)).not.toContain(id);
    await expect(community.moderate(id, user(reporter, Role.BRANCH_ADMIN), { decision: 'PUBLISHED', version: mine.items[0].version, notes: 'Fictional notes' }))
      .rejects.toMatchObject({ status: 403 });
  });

  it('L3: unknown fields are refused and the audit keeps no personal values', async () => {
    const admin = await f.account(null, Role.SUPER_ADMIN);
    const id = await f.person('Audited Person');
    const patch = async (body: object) => supertest(f.app.getHttpServer()).patch(`/genealogy/people/${id}`)
      .set('Authorization', `Bearer ${await f.token(admin)}`)
      .send({ version: 1, justificationReason: 'Fictional correction of a record', ...body });
    expect((await patch({ claimedByUserId: admin })).status).toBe(400);
    expect((await patch({ currentAddress: 'Madeup Street 5' })).status).toBe(200);
    const row = (await f.db.query(
      "SELECT old_value, new_value FROM audit_outbox WHERE action = 'GENEALOGY_UPDATE_PERSON' AND entity_id = $1", [id])).rows[0];
    expect(row.new_value).toMatchObject({ currentAddress: 'changed' });
    expect(JSON.stringify(row)).not.toContain('Madeup Street');
    expect(JSON.stringify(row)).not.toContain('1980-01-01');
  });
});
