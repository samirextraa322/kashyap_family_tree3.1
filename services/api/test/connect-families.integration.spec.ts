import { randomUUID } from 'crypto';
import { readFileSync } from 'fs';
import { join } from 'path';
import { FamilyConnectionsService } from '../src/modules/families/connections.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { moveRecordsForMerge } from '../src/database/repositories/person-merge';
import { startedFamilies, StartedFamilies, Who } from './helpers/started-families';

/** Connecting two families: the ask, the two yeses, the admins' days, and ending it. Every name is made up. */
describe('Connecting two families', () => {
  const before = process.env.FAMILIES_CONNECT_ENABLED;
  let t: StartedFamilies;
  type Family = Awaited<ReturnType<StartedFamilies['start']>>;
  let A: Family, B: Family, C: Family;
  /** A: Sita and the record of Bikram. B: Bikram and the record of Sita. */
  let bikramInA: string, sitaInB: string;

  const married = (a: string, b: string, status = 'CURRENT') => t.db.query(
    "INSERT INTO spouse_links (person_id, spouse_id, status, confidence, family_id) SELECT $1, $2, $3, 'VERIFIED', family_id FROM persons WHERE id = $1", [a, b, status]);
  const gender = (id: string, value: string) => t.db.query('UPDATE persons SET gender = $2 WHERE id = $1', [id, value]);

  beforeAll(async () => {
    process.env.FAMILIES_CONNECT_ENABLED = 'true';
    t = await startedFamilies('connect_families');
    A = await t.start('Sita Zalkul');
    B = await t.start('Bikram Bemrai');
    C = await t.start('Carl Dorvan');
    await gender(A.who.personId, 'FEMALE');
    bikramInA = await t.person(A.branch, 'Bikram Bemrai');
    sitaInB = await t.person(B.branch, 'Sita Zalkul', '1980-01-01', 'FEMALE');
    await married(A.who.personId, bikramInA);
    await married(B.who.personId, sitaInB);
  }, 180000);
  afterAll(async () => {
    await t?.close();
    if (before === undefined) delete process.env.FAMILIES_CONNECT_ENABLED; else process.env.FAMILIES_CONNECT_ENABLED = before;
  });
  beforeEach(async () => {
    await t.db.query('DELETE FROM family_connections');
    await t.db.query('DELETE FROM chat_blocks');
    await t.db.query('UPDATE user_accounts SET deletion_requested_at = NULL, deletion_effective_at = NULL');
  });

  const ask = async (who: Who = A.who, body: object = {}) => (await t.must(who, 'post', '/family-connections', body)) as { connectionId: string; code: string };
  const answer = (who: Who, code: string, body: object = {}) => t.call(who, 'post', '/family-connections/answer', { code, accept: true, ...body });
  const confirm = (who: Who, id: string, same: unknown = true) => t.call(who, 'post', `/family-connections/${id}/confirm`, { same });
  /** Asked and answered, waiting for the asker to say who that was. */
  const answeredOnly = async () => {
    const asked = await ask();
    const res = await answer(B.who, asked.code);
    expect([res.status, res.body.errorCode]).toEqual([200, undefined]);
    return asked.connectionId;
  };
  const connect = async () => {
    const id = await answeredOnly();
    expect((await confirm(A.who, id)).body.state).toBe('WAITING_PERIOD');
    return id;
  };
  const mine = async (who: Who, id: string) =>
    ((await t.must(who, 'get', '/family-connections')).connections as Array<Record<string, any>>).find((c) => c.connectionId === id)!;
  /** The objection days are over, without waiting for them. */
  const daysPass = () => t.db.query("UPDATE family_connections SET opens_at = CURRENT_TIMESTAMP - INTERVAL '1 second' WHERE status = 'ANSWERED'");
  const sees = async (who: Who, personId: string) => (await t.call(who, 'get', `/genealogy/people/${personId}`)).status;
  const refused = async (res: { status: number; body: { errorCode?: string } }, status: number, code: string) =>
    expect([res.status, res.body.errorCode]).toEqual([status, code]);
  /** A second admin of a family, with their own account. */
  const admin = async (family: Family, name: string) => {
    const who = await t.member(family.branch, name);
    await t.must(family.who, 'post', `/families/${family.family}/admins`, { personId: who.personId });
    return who;
  };

  it('goes from ask to open: both yeses, seven days, then the spouse is seen from both sides', async () => {
    const asked = await ask();
    expect(asked.code).toMatch(/^[A-Za-z0-9_-]{43}$/);
    const kept = (await t.db.query('SELECT token_hash, expires_at > CURRENT_TIMESTAMP AS later FROM family_connections')).rows[0];
    expect([kept.token_hash === asked.code, kept.later]).toEqual([false, true]);

    const look = await t.must(B.who, 'post', '/family-connections/look', { code: asked.code });
    expect(Object.keys(look).sort()).toEqual(['expiresAt', 'familyNameEnglish', 'familyNameNepali', 'personNameEnglish', 'personNameNepali', 'spouseNameEnglish', 'spouseNameNepali']);
    expect([look.familyNameEnglish, look.personNameEnglish, look.spouseNameEnglish]).toEqual(['Sita Zalkul family', 'Sita Zalkul', 'Bikram Bemrai']);
    expect((await mine(A.who, asked.connectionId))).toMatchObject({ state: 'WAITING_ANSWER', otherFamilyNameEnglish: null, canUndo: true, people: [] });

    const yes = await answer(B.who, asked.code);
    expect(yes.body.connection).toMatchObject({ state: 'WAITING_CONFIRMATION', familyId: B.family, otherFamilyNameEnglish: 'Sita Zalkul family', opensAt: null, canConfirm: false, canObject: true, canApprove: false, people: [] });
    expect(yes.body.connection.otherSideSays).toBeUndefined();
    const sure = await confirm(A.who, asked.connectionId);
    expect(sure.body).toMatchObject({ state: 'WAITING_PERIOD', otherFamilyNameEnglish: 'Bikram Bemrai family', canConfirm: false, canApprove: true, people: [] });
    expect([await sees(A.who, B.who.personId), await sees(B.who, A.who.personId)]).toEqual([404, 404]);
    const days = (new Date(sure.body.opensAt).getTime() - Date.now()) / 86_400_000;
    expect([days > 6.99, days <= 7.01]).toEqual([true, true]);

    await daysPass();
    expect([await sees(A.who, B.who.personId), await sees(B.who, A.who.personId), await sees(C.who, A.who.personId), await sees(C.who, B.who.personId)])
      .toEqual([200, 200, 404, 404]);
    expect(await mine(A.who, asked.connectionId)).toMatchObject({
      state: 'OPEN', otherFamilyNameEnglish: 'Bikram Bemrai family', canObject: false, canUndo: true,
      people: [{ personId: B.who.personId, nameEnglish: 'Bikram Bemrai', relation: 'SPOUSE' }],
    });
    // Nothing was copied or moved: each family has the people it had.
    const counts = (await t.db.query('SELECT family_id, count(*)::int AS n FROM persons WHERE family_id = ANY($1) GROUP BY 1', [[A.family, B.family]])).rows;
    expect(counts.map((r) => r.n)).toEqual([2, 2]);
  });

  it('pressing twice gives one result, and a code works once', async () => {
    const first = await ask();
    const second = await ask();
    await refused(await t.call(B.who, 'post', '/family-connections/look', { code: first.code }), 404, 'CONNECT_CODE_UNAVAILABLE');
    const both = await Promise.all([answer(B.who, second.code), answer(B.who, second.code)]);
    expect(both.map((r) => [r.status, r.body.connection?.state])).toEqual([[200, 'WAITING_CONFIRMATION'], [200, 'WAITING_CONFIRMATION']]);
    await refused(await answer(C.who, second.code), 404, 'CONNECT_CODE_UNAVAILABLE');
    await refused(await t.call(B.who, 'post', '/family-connections/answer', { code: second.code, accept: false }), 404, 'CONNECT_CODE_UNAVAILABLE');
  });

  it('yes and no at the same moment: one of them counts', async () => {
    const { code, connectionId } = await ask();
    const both = await Promise.all([answer(B.who, code), t.call(B.who, 'post', '/family-connections/answer', { code, accept: false })]);
    expect(both.map((r) => r.status).sort()).toEqual([200, 404]);
    expect(['WAITING_CONFIRMATION', 'DECLINED']).toContain((await mine(A.who, connectionId)).state);
  });

  it('refuses a code that is unknown, over or taken back, all in the same words', async () => {
    const { code, connectionId } = await ask();
    const dead = async (value: string) => {
      await refused(await t.call(B.who, 'post', '/family-connections/look', { code: value }), 404, 'CONNECT_CODE_UNAVAILABLE');
      await refused(await answer(B.who, value), 404, 'CONNECT_CODE_UNAVAILABLE');
    };
    await dead('x'.repeat(43));
    await dead('short');
    await t.db.query("UPDATE family_connections SET expires_at = CURRENT_TIMESTAMP - INTERVAL '1 second'");
    await dead(code);
    expect((await mine(A.who, connectionId)).state).toBe('EXPIRED');
    await t.db.query("UPDATE family_connections SET expires_at = CURRENT_TIMESTAMP + INTERVAL '1 day'");
    await t.must(A.who, 'post', `/family-connections/${connectionId}/undo`);
    await dead(code);
    expect((await mine(A.who, connectionId)).state).toBe('WITHDRAWN');
  });

  it('no is final, and the one who said no keeps no page about the asking family', async () => {
    const { code, connectionId } = await ask();
    const no = await t.must(B.who, 'post', '/family-connections/answer', { code, accept: false });
    expect(no).toEqual({ connection: null });
    expect((await t.must(B.who, 'get', '/family-connections')).connections).toEqual([]);
    expect((await mine(A.who, connectionId))).toMatchObject({ state: 'DECLINED', otherFamilyNameEnglish: null });
  });

  it('asks only for a marriage that is recorded, stands and is the caller’s to speak for', async () => {
    const member = await t.member(A.branch, 'Gita Zalkul');
    await refused(await t.call(member, 'post', '/family-connections', {}), 409, 'CONNECT_NO_MARRIAGE');
    await refused(await t.call(member, 'post', '/family-connections', { personId: A.who.personId, spouseId: bikramInA }), 403, 'CONNECT_ADMIN_REQUIRED');
    // A record of another family, and one that does not exist, are answered alike.
    for (const spouseId of [sitaInB, randomUUID()]) {
      await refused(await t.call(A.who, 'post', '/family-connections', { spouseId }), 409, 'CONNECT_NO_MARRIAGE');
    }
    await refused(await t.call(A.who, 'post', '/family-connections', { familyId: B.family }), 404, 'FAMILY_NOT_FOUND');
    await t.db.query("UPDATE spouse_links SET status = 'DIVORCED' WHERE person_id = $1", [A.who.personId]);
    await refused(await t.call(A.who, 'post', '/family-connections', { spouseId: bikramInA }), 409, 'CONNECT_NO_MARRIAGE');
    await t.db.query("UPDATE spouse_links SET status = 'CURRENT' WHERE person_id = $1", [A.who.personId]);
    // Somebody with an account speaks for themself.
    const wife = await t.person(A.branch, 'Mina Zalkul', '1980-01-01', 'FEMALE');
    await married(member.personId, wife);
    await refused(await t.call(A.who, 'post', '/family-connections', { personId: member.personId, spouseId: wife }), 403, 'CONNECT_THEY_MUST_ANSWER');
  });

  it('a child neither asks nor answers, nor does an account that is being deleted', async () => {
    const child = await t.member(B.branch, 'Kanchha Bemrai', '2015-01-01');
    await refused(await t.call(child, 'post', '/family-connections', {}), 403, 'MINOR_NOT_ALLOWED');
    const { code } = await ask();
    await refused(await answer(child, code), 403, 'MINOR_NOT_ALLOWED');
    await refused(await t.call(child, 'post', '/family-connections/look', { code }), 403, 'MINOR_NOT_ALLOWED');
    await t.db.query("UPDATE user_accounts SET deletion_requested_at = NOW(), deletion_effective_at = NOW() + INTERVAL '7 days' WHERE id = $1", [B.who.userId]);
    await refused(await answer(B.who, code), 409, 'CONNECT_ACCOUNT_CLOSING');
    await t.db.query('UPDATE user_accounts SET deletion_requested_at = NULL, deletion_effective_at = NULL');
    await t.db.query("UPDATE user_accounts SET deletion_requested_at = NOW(), deletion_effective_at = NOW() + INTERVAL '7 days' WHERE id = $1", [A.who.userId]);
    await refused(await answer(B.who, code), 404, 'CONNECT_CODE_UNAVAILABLE');
  });

  it('a block wins: the code is dead between them, and an open connection closes both ways', async () => {
    const block = (a: Who, b: Who) => t.db.query('INSERT INTO chat_blocks (blocker_id, blocked_id) VALUES ($1, $2)', [a.userId, b.userId]);
    const { code } = await ask();
    await block(B.who, A.who);
    await refused(await t.call(B.who, 'post', '/family-connections/look', { code }), 404, 'CONNECT_CODE_UNAVAILABLE');
    await refused(await answer(B.who, code), 404, 'CONNECT_CODE_UNAVAILABLE');
    await t.db.query('DELETE FROM chat_blocks');
    const id = (await answer(B.who, code)).body.connection.connectionId;
    await confirm(A.who, id);
    await daysPass();
    expect(await sees(A.who, B.who.personId)).toBe(200);
    await block(A.who, B.who);
    expect([await sees(A.who, B.who.personId), await sees(B.who, A.who.personId)]).toEqual([404, 404]);
  });

  it('the answer must come from the spouse, from their own family, with the marriage recorded there', async () => {
    const { code } = await ask();
    await refused(await answer(A.who, code), 409, 'CONNECT_SAME_FAMILY');
    await refused(await answer(C.who, code), 409, 'CONNECT_NO_MARRIAGE');
    const second = await admin(B, 'Hari Bemrai');
    await refused(await answer(second, code, { personId: B.who.personId, spouseId: sitaInB }), 403, 'CONNECT_THEY_MUST_ANSWER');
    const plain = await t.member(B.branch, 'Sano Bemrai');
    await refused(await answer(plain, code, { personId: B.who.personId, spouseId: sitaInB }), 403, 'CONNECT_ADMIN_REQUIRED');
    // Records of the asking family are not the answerer's to name.
    await refused(await answer(B.who, code, { spouseId: A.who.personId }), 409, 'CONNECT_NO_MARRIAGE');
  });

  it('a forwarded code does not connect somebody else when the spouse has an account in the asking family', async () => {
    const spouse = await t.member(A.branch, 'Raju Zalkul');
    const wife = await t.member(A.branch, 'Tara Zalkul');
    await married(wife.personId, spouse.personId);
    const { code } = await ask(wife);
    const other = await t.person(C.branch, 'Somebody Dorvan', '1980-01-01', 'FEMALE');
    await married(C.who.personId, other);
    await refused(await answer(C.who, code), 403, 'CONNECT_THEY_MUST_ANSWER');
    await t.db.query('DELETE FROM spouse_links WHERE person_id = ANY($1)', [[wife.personId, C.who.personId]]);
  });

  it('for a couple without accounts the admins of both sides say yes', async () => {
    const [ram, rita] = [await t.person(A.branch, 'Ram Zalkul'), await t.person(A.branch, 'Rita Dorvan', '1980-01-01', 'FEMALE')];
    const [rita2, ram2] = [await t.person(B.branch, 'Rita Dorvan', '1980-01-01', 'FEMALE'), await t.person(B.branch, 'Ram Zalkul')];
    await married(ram, rita);
    await married(rita2, ram2);
    const { code, connectionId } = await ask(A.who, { personId: ram, spouseId: rita });
    // The two the wrong way round.
    await refused(await answer(B.who, code, { personId: ram2, spouseId: rita2 }), 409, 'CONNECT_RECORDS_DO_NOT_MATCH');
    const yes = await answer(B.who, code, { personId: rita2, spouseId: ram2 });
    expect([yes.status, yes.body.connection?.state]).toEqual([200, 'WAITING_CONFIRMATION']);
    expect((await confirm(A.who, connectionId)).body.state).toBe('WAITING_PERIOD');
    await daysPass();
    // The admin is not of the couple: the connection is listed, and nobody of the other side is shown to them.
    expect((await mine(A.who, connectionId)).people).toEqual([]);
    expect(await sees(A.who, rita2)).toBe(404);
  });

  it('tells the admins of both families and the couple, with nothing about anybody in the notice', async () => {
    const second = await admin(A, 'Uma Zalkul');
    const plain = await t.member(B.branch, 'Dil Bemrai');
    await t.db.query('DELETE FROM audit_outbox');
    const id = await connect();
    const sent = (await t.db.query("SELECT action, entity_id, new_value FROM audit_outbox WHERE entity_type = 'FAMILY_CONNECTION' AND action = 'FAMILY_CONNECTION_TO_REVIEW'")).rows;
    expect(sent).toHaveLength(1);
    expect(Object.keys(sent[0].new_value)).toEqual(['recipientIds']);
    expect(sent[0].entity_id).toBe(id);
    const admins = (await t.db.query("SELECT account_id FROM family_memberships WHERE family_id = ANY($1) AND role IN ('OWNER', 'ADMIN') AND account_id <> $2",
      [[A.family, B.family], A.who.userId])).rows.map((r) => r.account_id as string);
    expect(admins).toEqual(expect.arrayContaining([B.who.userId, second.userId]));
    expect(sent[0].new_value.recipientIds.sort()).toEqual(admins.sort());
    expect(sent[0].new_value.recipientIds).not.toContain(plain.userId);
    const all = JSON.stringify((await t.db.query("SELECT new_value, old_value FROM audit_outbox WHERE entity_type = 'FAMILY_CONNECTION'")).rows);
    expect(all).not.toMatch(/Zalkul|Bemrai|[A-Za-z0-9_-]{43}/);
  });

  it('an objection keeps it closed until the objecting side takes it back', async () => {
    const id = await connect();
    const act = (who: Who, what: string) => t.call(who, 'post', `/family-connections/${id}/${what}`);
    const plain = await t.member(A.branch, 'Nani Zalkul');
    await refused(await act(plain, 'object'), 404, 'CONNECTION_NOT_FOUND');
    await refused(await act(C.who, 'object'), 404, 'CONNECTION_NOT_FOUND');
    await refused(await act(C.who, 'undo'), 404, 'CONNECTION_NOT_FOUND');
    expect((await act(A.who, 'object')).body).toMatchObject({ state: 'OBJECTED', objectedByMySide: true, canWithdrawObjection: true, canApprove: false });
    expect((await act(A.who, 'object')).status).toBe(200);
    await daysPass();
    expect([await sees(A.who, B.who.personId), await sees(B.who, A.who.personId)]).toEqual([404, 404]);
    await refused(await act(A.who, 'approve'), 409, 'CONNECT_WITHDRAW_FIRST');
    // The other side can neither take the objection back nor approve it away.
    expect((await act(B.who, 'withdraw-objection')).body.state).toBe('OBJECTED');
    expect((await act(B.who, 'approve')).body.state).toBe('OBJECTED');
    expect((await act(A.who, 'withdraw-objection')).body.state).toBe('OPEN');
    expect([await sees(A.who, B.who.personId), await sees(B.who, A.who.personId)]).toEqual([200, 200]);
    await refused(await act(A.who, 'object'), 409, 'CONNECT_ALREADY_OPEN');
  });

  it('opens before the days are over only when an admin of each side approves', async () => {
    const id = await connect();
    const approve = async (who: Who) => (await t.must(who, 'post', `/family-connections/${id}/approve`)).state;
    expect(await approve(A.who)).toBe('WAITING_PERIOD');
    expect(await approve(A.who)).toBe('WAITING_PERIOD');
    expect(await approve(await admin(A, 'Bina Zalkul'))).toBe('WAITING_PERIOD');
    expect(await sees(A.who, B.who.personId)).toBe(404);
    expect(await approve(B.who)).toBe('OPEN');
    expect([await sees(A.who, B.who.personId), await sees(B.who, A.who.personId)]).toEqual([200, 200]);
  });

  it('either side undoes it, at once, and may ask again', async () => {
    for (const who of [() => A.who, () => B.who]) {
      await t.db.query('DELETE FROM family_connections');
      const id = await connect();
      await daysPass();
      expect(await sees(A.who, B.who.personId)).toBe(200);
      expect((await t.must(who(), 'post', `/family-connections/${id}/undo`)).state).toBe('UNDONE');
      expect((await t.must(who(), 'post', `/family-connections/${id}/undo`)).state).toBe('UNDONE');
      expect([await sees(A.who, B.who.personId), await sees(B.who, A.who.personId)]).toEqual([404, 404]);
    }
    expect((await answer(B.who, (await ask()).code)).status).toBe(200);
  });

  it('after the yes only the asker is told, and only the asker is shown who says they answered', async () => {
    const second = await admin(A, 'Lila Zalkul');
    const other = await admin(B, 'Maya Bemrai');
    await t.db.query('DELETE FROM audit_outbox');
    const id = await answeredOnly();
    const sent = (await t.db.query("SELECT action, new_value FROM audit_outbox WHERE entity_type = 'FAMILY_CONNECTION' AND action <> 'FAMILY_CONNECTION_ASKED'")).rows;
    expect(sent).toEqual([{ action: 'FAMILY_CONNECTION_ANSWERED', new_value: { recipientIds: [A.who.userId] } }]);
    expect(await mine(A.who, id)).toMatchObject({
      state: 'WAITING_CONFIRMATION', canConfirm: true, canApprove: false, opensAt: null, otherFamilyNameEnglish: null, people: [],
      otherSideSays: { personNameEnglish: 'Bikram Bemrai', familyNameEnglish: 'Bikram Bemrai family' },
    });
    for (const who of [second, B.who, other]) {
      const seen = await mine(who, id);
      expect([seen.canConfirm, seen.otherSideSays]).toEqual([false, undefined]);
    }
    expect((await mine(second, id)).otherFamilyNameEnglish).toBeNull();
    // Nobody else can confirm it, and approving waits for the asker.
    for (const who of [second, B.who, other, C.who]) await refused(await confirm(who, id), 404, 'CONNECTION_NOT_FOUND');
    for (const who of [A.who, B.who]) await refused(await t.call(who, 'post', `/family-connections/${id}/approve`), 409, 'CONNECT_NOT_CONFIRMED');
    expect((await confirm(A.who, id, 'yes')).status).toBe(400);
    // An objection is taken, and stays when the asker confirms.
    expect((await t.must(B.who, 'post', `/family-connections/${id}/object`)).state).toBe('WAITING_CONFIRMATION');
    expect((await confirm(A.who, id)).body.state).toBe('OBJECTED');
    await daysPass();
    expect(await sees(A.who, B.who.personId)).toBe(404);
  });

  it('confirming twice is one confirmation, and it cannot then be turned into a no', async () => {
    const id = await answeredOnly();
    await t.db.query('DELETE FROM audit_outbox');
    const both = await Promise.all([confirm(A.who, id), confirm(A.who, id)]);
    expect(both.map((r) => r.body.state)).toEqual(['WAITING_PERIOD', 'WAITING_PERIOD']);
    expect((await t.db.query("SELECT count(*)::int AS n FROM audit_outbox WHERE action = 'FAMILY_CONNECTION_TO_REVIEW'")).rows[0].n).toBe(1);
    await refused(await confirm(A.who, id, false), 409, 'CONNECT_NOT_WAITING');
  });

  it('the asker says it was not them: it ends, the one who answered is told and keeps nothing', async () => {
    const id = await answeredOnly();
    await t.db.query('DELETE FROM audit_outbox');
    expect((await confirm(A.who, id, false)).body).toMatchObject({ state: 'DECLINED', otherFamilyNameEnglish: null, canConfirm: false });
    expect((await confirm(A.who, id, false)).status).toBe(200);
    expect((await t.db.query('SELECT action, new_value FROM audit_outbox')).rows).toEqual([{ action: 'FAMILY_CONNECTION_DECLINED', new_value: { recipientIds: [B.who.userId] } }]);
    await refused(await confirm(A.who, id), 409, 'CONNECT_NOT_WAITING');
    expect((await t.must(B.who, 'get', '/family-connections')).connections).toEqual([]);
  });

  it('never confirmed, it runs out after 72 hours and can be asked again', async () => {
    const id = await answeredOnly();
    const hours = (await t.db.query('SELECT extract(epoch FROM expires_at - answered_at) / 3600 AS h FROM family_connections')).rows[0].h;
    expect(Number(hours)).toBe(72);
    await t.db.query("UPDATE family_connections SET expires_at = CURRENT_TIMESTAMP - INTERVAL '1 second'");
    expect(await mine(A.who, id)).toMatchObject({ state: 'EXPIRED', canConfirm: false, canUndo: false, otherFamilyNameEnglish: null });
    expect((await mine(A.who, id)).otherSideSays).toBeUndefined();
    await refused(await confirm(A.who, id), 409, 'CONNECT_NOT_WAITING');
    await refused(await t.call(B.who, 'post', `/family-connections/${id}/object`), 409, 'CONNECT_NOT_WAITING');
    const next = await connect();
    expect(next).not.toBe(id);
  });

  it('confirming checks the marriage, the accounts and blocks again', async () => {
    const id = await answeredOnly();
    const still = async (change: () => Promise<unknown>, back: () => Promise<unknown>, status = 409, code = 'CONNECT_CHANGED') => {
      await change();
      await refused(await confirm(A.who, id), status, code);
      await back();
    };
    const marriage = (status: string, personId: string) => () => t.db.query('UPDATE spouse_links SET status = $2 WHERE person_id = $1', [personId, status]);
    await still(marriage('DIVORCED', A.who.personId), marriage('CURRENT', A.who.personId));
    await still(marriage('DIVORCED', B.who.personId), marriage('CURRENT', B.who.personId));
    await still(() => t.db.query('INSERT INTO chat_blocks (blocker_id, blocked_id) VALUES ($1, $2)', [B.who.userId, A.who.userId]),
      () => t.db.query('DELETE FROM chat_blocks'));
    const closing = (userId: string) => () => t.db.query("UPDATE user_accounts SET deletion_requested_at = NOW(), deletion_effective_at = NOW() + INTERVAL '7 days' WHERE id = $1", [userId]);
    const open = () => t.db.query('UPDATE user_accounts SET deletion_requested_at = NULL, deletion_effective_at = NULL');
    await still(closing(B.who.userId), open);
    await still(closing(A.who.userId), open, 409, 'CONNECT_ACCOUNT_CLOSING');
    // The record of the spouse in the asking family is now somebody's account: that one has to say yes.
    const late = await t.member(A.branch, 'Late Zalkul');
    const claim = (personId: string, userId: string | null) => t.db.query('UPDATE persons SET claimed_user_id = $2 WHERE id = $1', [personId, userId]);
    await claim(late.personId, null);
    await still(() => claim(bikramInA, late.userId), () => claim(bikramInA, null));
    expect((await confirm(A.who, id)).body.state).toBe('WAITING_PERIOD');
  });

  it('an account being deleted sees nothing across and is not shown, until the deletion is cancelled', async () => {
    await connect();
    await daysPass();
    const both = async () => [await sees(A.who, B.who.personId), await sees(B.who, A.who.personId)];
    expect(await both()).toEqual([200, 200]);
    for (const who of [A.who, B.who]) {
      await t.db.query("UPDATE user_accounts SET deletion_requested_at = NOW(), deletion_effective_at = NOW() + INTERVAL '7 days' WHERE id = $1", [who.userId]);
      expect(await both()).toEqual([404, 404]);
      await t.db.query('UPDATE user_accounts SET deletion_requested_at = NULL, deletion_effective_at = NULL');
      expect(await both()).toEqual([200, 200]);
    }
  });

  it('keeps one connection between two families for a couple, and allows a few asks a day', async () => {
    await connect();
    const again = await ask();
    await refused(await answer(B.who, again.code), 409, 'CONNECT_ALREADY');
    for (let n = 0; n < 3; n++) await ask();
    await refused(await t.call(A.who, 'post', '/family-connections', {}), 429, 'CONNECT_TOO_MANY');
  });

  it('with the switch off no route exists and nothing is read through, though the rows are there', async () => {
    const id = await connect();
    await daysPass();
    expect(await sees(A.who, B.who.personId)).toBe(200);
    process.env.FAMILIES_CONNECT_ENABLED = 'false';
    try {
      for (const [method, url] of [['get', ''], ['post', ''], ['post', '/look'], ['post', '/answer'], ['post', `/${id}/object`],
        ['post', `/${id}/withdraw-objection`], ['post', `/${id}/approve`], ['post', `/${id}/undo`], ['post', `/${id}/confirm`]] as const) {
        expect((await t.call(A.who, method, `/family-connections${url}`, {})).status).toBe(404);
      }
      expect((await t.call({ token: '' }, 'get', '/family-connections')).status).toBe(404);
      expect((await t.must(A.who, 'get', '/capabilities')).familiesConnect).toBe(false);
      for (const url of [`/genealogy/people/${B.who.personId}`, `/genealogy/people/${B.who.personId}/tree`, `/genealogy/people/${B.who.personId}/photo`]) {
        expect((await t.call(A.who, 'get', url)).status).toBe(404);
      }
      expect((await t.must(A.who, 'get', '/genealogy/search?query=Bikram')).items.map((i: { id: string }) => i.id)).toEqual([bikramInA]);
    } finally { process.env.FAMILIES_CONNECT_ENABLED = 'true'; }
    expect((await t.must(A.who, 'get', '/capabilities')).familiesConnect).toBe(true);
    expect(await sees(A.who, B.who.personId)).toBe(200);
  });

  it('a merge of two records keeps an answered connection, and takes back an ask that named the closed one', async () => {
    const twin = await t.person(A.branch, 'Bikram Bemrai');
    const merge = async (then: (row: Record<string, string>) => void) => {
      const undone = new Error('put everything back');
      await expect(t.db.transaction(async (client) => {
        await moveRecordsForMerge(client, { from: bikramInA, to: twin, actorId: A.who.userId, accountMoved: false });
        then((await client.query('SELECT status, a_spouse_id FROM family_connections')).rows[0]);
        throw undone;
      })).rejects.toBe(undone);
    };
    await ask();
    await merge((row) => expect(row.status).toBe('WITHDRAWN'));
    await t.db.query('DELETE FROM family_connections');
    await connect();
    await merge((row) => expect(row).toEqual({ status: 'ANSWERED', a_spouse_id: twin }));
  });

  describe('telling of one that opened by itself', () => {
    const sweep = () => t.f.moduleRef.get(FamilyConnectionsService, { strict: false }).tellOpened();
    const opened = async (id: string) => (await t.db.query(
      "SELECT actor_id, actor_role, new_value->'recipientIds' AS ids FROM audit_outbox WHERE action = 'FAMILY_CONNECTION_OPENED' AND entity_id = $1", [id])).rows;

    it('tells the couple and the admins of both sides once, however often and by however many servers it looks', async () => {
      const id = await connect();
      expect([await sweep(), await opened(id)]).toEqual([0, []]);
      // Long over, as when no server was running at the moment.
      await t.db.query("UPDATE family_connections SET opens_at = CURRENT_TIMESTAMP - INTERVAL '30 days' WHERE id = $1", [id]);
      expect((await Promise.all([sweep(), sweep()])).sort()).toEqual([0, 1]);
      expect(await sweep()).toBe(0);
      const rows = await opened(id);
      expect(rows).toHaveLength(1);
      expect([rows[0].actor_id, rows[0].actor_role]).toEqual([null, 'SYSTEM']);
      // Both families' admins and the couple (A's and B's founders), nobody left out for having acted.
      const admins = (await t.db.query(
        "SELECT account_id AS id FROM family_memberships WHERE family_id = ANY($1::uuid[]) AND status = 'ACTIVE' AND role IN ('OWNER', 'ADMIN')",
        [[A.family, B.family]])).rows.map((r) => r.id as string);
      expect(admins).toEqual(expect.arrayContaining([A.who.userId, B.who.userId]));
      expect([...rows[0].ids].sort()).toEqual(admins.sort());
      // And it is delivered like any other notice, though nobody did anything.
      const record = (await t.db.query("SELECT * FROM audit_outbox WHERE action = 'FAMILY_CONNECTION_OPENED' AND entity_id = $1", [id])).rows[0];
      const delivered = await t.f.moduleRef.get(NotificationDispatcherService, { strict: false }).processRecord(record);
      expect(JSON.stringify(delivered)).toContain(A.who.userId);
      const inbox = (await t.db.query('SELECT recipient_user_id, destination FROM notification_inbox WHERE outbox_id = $1', [record.id])).rows;
      expect(inbox.map((r) => r.recipient_user_id)).toEqual(expect.arrayContaining([A.who.userId, B.who.userId]));
      expect(inbox[0].destination).toBe('/family');
    });

    it('tells once when an objection is taken back after the days, and nothing while it stands', async () => {
      const id = await connect();
      await t.must(B.who, 'post', `/family-connections/${id}/object`);
      await daysPass();
      expect([await sweep(), await opened(id)]).toEqual([0, []]);
      await t.must(B.who, 'post', `/family-connections/${id}/withdraw-objection`);
      expect([await sweep(), await sweep()]).toEqual([1, 0]);
      expect(await opened(id)).toHaveLength(1);
    });

    it('says nothing again where the admins’ approval already told, nor of one that was undone', async () => {
      const id = await connect();
      await t.must(A.who, 'post', `/family-connections/${id}/approve`);
      await t.must(B.who, 'post', `/family-connections/${id}/approve`);
      expect(await opened(id)).toHaveLength(1);
      expect([await sweep(), (await opened(id)).length]).toEqual([0, 1]);

      await t.db.query('DELETE FROM family_connections');
      const undone = await connect();
      await daysPass();
      await t.must(A.who, 'post', `/family-connections/${undone}/undo`);
      expect([await sweep(), await opened(undone)]).toEqual([0, []]);
    });

    it('says nothing with the switch off', async () => {
      const id = await connect();
      await daysPass();
      process.env.FAMILIES_CONNECT_ENABLED = 'false';
      try {
        expect([await sweep(), await opened(id)]).toEqual([0, []]);
      } finally { process.env.FAMILIES_CONNECT_ENABLED = 'true'; }
      expect(await sweep()).toBe(1);
    });
  });

  it('migration 155 lets a family notice into the inbox, and can be undone and put on again', async () => {
    const sql = (kind: string) => readFileSync(join(__dirname, `../../../database/migrations/155_family_notice_destination${kind}.sql`), 'utf8');
    const allows = async () => (await t.db.query(
      "SELECT pg_get_constraintdef(oid) AS def FROM pg_constraint WHERE conname = 'notification_inbox_destination_check'")).rows[0].def.includes("'/family'");
    expect(await allows()).toBe(true);
    await t.db.query(sql('.down'));
    expect(await allows()).toBe(false);
    await t.db.query(sql(''));
    expect(await allows()).toBe(true);
  });

  it('undoing migration 154 removes the table, and it can be put on again', async () => {
    await connect();
    const sql = (kind: string) => readFileSync(join(__dirname, `../../../database/migrations/154_connect_families${kind}.sql`), 'utf8');
    const undone = new Error('put everything back');
    await expect(t.db.transaction(async (client) => {
      const there = async () => (await client.query("SELECT to_regclass('public.family_connections') IS NOT NULL AS there")).rows[0].there;
      const people = async () => (await client.query('SELECT count(*)::int AS n FROM persons')).rows[0].n;
      const before154 = await people();
      await client.query(sql('.down'));
      expect([await there(), await people()]).toEqual([false, before154]);
      await client.query(sql(''));
      expect([await there(), await people()]).toEqual([true, before154]);
      throw undone;
    })).rejects.toBe(undone);
  });
});
