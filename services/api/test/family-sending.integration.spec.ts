import { ChangeRequestStatus, ErrorCode, FamilySendingPersonDto, Role } from '@kashyap/contracts';
import { randomUUID } from 'crypto';
import * as request from 'supertest';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { FamilyAddService, OPEN_ADDITION_LIMIT } from '../src/modules/change-requests/family-add.service';
import { FamilySendingService } from '../src/modules/change-requests/family-sending.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// FAMILY-TONIGHT: the close family in one sending. Fictional people only.
describe('FAMILY-TONIGHT (PostgreSQL)', () => {
  let f: FamilyFixture;
  let cr: ChangeRequestsService;
  let fam: FamilyAddService;
  let sending: FamilySendingService;

  beforeAll(async () => {
    f = await familyFixture('family_sending');
    cr = f.moduleRef.get(ChangeRequestsService);
    fam = f.moduleRef.get(FamilyAddService, { strict: false });
    sending = f.moduleRef.get(FamilySendingService, { strict: false });
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  let n = 0;
  const tag = () => { const i = n++; return `${'bcdfghjklm'[i % 10]}${'aeiou'[Math.floor(i / 10) % 5]}${'nprst'[i % 5]}`; };
  /** A member with no relatives in the tree yet, as somebody abroad on the first evening. */
  const loner = async (birth: string | null = '1990-01-01') => {
    const t = tag();
    return { ...(await f.member(`Self${t} Test`, { birth })), t };
  };
  const person = (key: string, relation: FamilySendingPersonDto['relation'], name: string, gender = 'MALE',
    extra: Partial<FamilySendingPersonDto> = {}): FamilySendingPersonDto =>
    ({ key, relation, primaryNameEnglish: name, gender, livingStatus: 'LIVING', ...extra });
  /** Father, mother, and the father's two parents. */
  const four = (t: string): FamilySendingPersonDto[] => [
    person('ff', 'PARENT', `Gopal${t} Grand`, 'MALE', { of: { key: 'f' }, livingStatus: 'DECEASED' }),
    person('f', 'PARENT', `Hari${t} Father`),
    person('m', 'PARENT', `Maya${t} Mother`, 'FEMALE'),
    person('fm', 'PARENT', `Gita${t} Grand`, 'FEMALE', { of: { key: 'f' }, livingStatus: 'DECEASED' }),
  ];
  const send = (who: Member, people: FamilySendingPersonDto[], sendingId: string = randomUUID()) =>
    sending.send(who.userId, { sendingId, people });
  const rows = async (who: Member) => (await f.db.query(
    `SELECT id, request_type, status, relative_state, family_sending_id, waits_for_id, target_person_id, reason,
            proposed_changes FROM genealogy_change_requests WHERE requester_user_id = $1 ORDER BY created_at, id`,
    [who.userId],
  )).rows;
  const named = async (name: string) => (await f.db.query(
    'SELECT p.id FROM persons p JOIN person_names n ON n.person_id = p.id WHERE n.full_name = $1', [name])).rows;
  /** A mother in the tree and her husband, who is not yet recorded as this member's father. */
  const withMothersHusband = async (me: Member & { t: string }, name: string) => {
    const mother = await f.member(`Ama${me.t} Test`, { gender: 'FEMALE', birth: '1962-01-01' });
    await f.parent(mother.personId, me.personId);
    const husband = await f.person(name);
    await f.spouses(mother.personId, husband);
    return { mother, husband };
  };
  const byName = (list: Awaited<ReturnType<typeof rows>>, name: string) =>
    list.find((row) => row.proposed_changes.primaryNameEnglish === name)!;
  const admin = async (role: Role = Role.SUPER_ADMIN, branch: string = f.branchId) => {
    const id = await f.account(null, role);
    await f.db.query('UPDATE user_roles SET branch_id = $2 WHERE user_id = $1', [id, branch]);
    return { id, roles: [role], roleAssignments: [{ role, branchId: branch }], branchIds: [branch] } as never;
  };

  it('stores four people, grandparents behind their parent, and saves nobody in the tree at once', async () => {
    const me = await loner();
    const result = await send(me, four(me.t));
    expect(result.people.map((p) => [p.key, p.status, p.confirmation])).toEqual([
      ['f', 'SENT', 'ADMIN'], ['m', 'SENT', 'ADMIN'], ['ff', 'SENT', 'FIRST'], ['fm', 'SENT', 'FIRST'],
    ]);
    const stored = await rows(me);
    expect(stored).toHaveLength(4);
    expect(new Set(stored.map((r) => r.family_sending_id))).toEqual(new Set([result.sendingId]));
    expect(byName(stored, `Gopal${me.t} Grand`)).toMatchObject(
      { status: 'ON_HOLD', waits_for_id: byName(stored, `Hari${me.t} Father`).id, target_person_id: null });
    for (const p of four(me.t)) expect(await named(p.primaryNameEnglish!)).toHaveLength(0);
  });

  it('gives a row the same route a single addition gets', async () => {
    const me = await loner();
    const mother = await f.member(`Mum${me.t} Test`, { gender: 'FEMALE', birth: '1962-01-01' });
    await f.parent(mother.personId, me.personId);
    const single = await cr.submitRequest(me.userId, {
      type: 'ADD_PARENT' as never, targetPersonId: me.personId, reason: 'Fictional',
      proposedChanges: { primaryNameEnglish: `Solo${me.t} Father`, gender: 'MALE', livingStatus: 'DECEASED' },
    });
    await cr.withdraw(single.id, me.userId);
    const result = await send(me, [person('f', 'PARENT', `Hari${me.t} Father`, 'MALE', { livingStatus: 'DECEASED' })]);
    expect(single.confirmation).toBe('RELATIVE');
    expect(result.people[0].confirmation).toBe('RELATIVE');
    await expect(fam.confirm(result.people[0].requestId!, mother.userId)).resolves.toEqual({ status: 'CONFIRMED' });

    const noDate = await loner(null);
    const without = await send(noDate, [person('c', 'CHILD', `Babu${noDate.t} Child`)]);
    expect(without.people[0].confirmation).toBe('ADMIN');
  });

  it('adds nobody twice when sent twice, at once or later, or under a new number', async () => {
    const me = await loner();
    const id = randomUUID();
    const [a, b] = await Promise.all([send(me, four(me.t), id), send(me, four(me.t), id)]);
    expect(b.people).toEqual(a.people);
    expect((await send(me, four(me.t), id)).people).toEqual(a.people);
    expect(await rows(me)).toHaveLength(4);
    // A row edited after an answer that never arrived is not quietly reported as sent.
    const edited = four(me.t).map((p) => (p.key === 'm' ? { ...p, primaryNameEnglish: `Mina${me.t} Mother` } : p));
    expect((await send(me, edited, id)).people.find((p) => p.key === 'm')!.status).toBe('ALREADY_WAITING');
    expect(await rows(me)).toHaveLength(4);

    // The draft was lost, so a new number: the waiting ones are recognised, their parents' parents too.
    const again = await send(me, four(me.t));
    expect(again.people.map((p) => p.status)).toEqual(['ALREADY_WAITING', 'ALREADY_WAITING', 'ALREADY_WAITING', 'ALREADY_WAITING']);
    expect(await rows(me)).toHaveLength(4);
  });

  it('stores nothing when one row is wrong, and says which row', async () => {
    const me = await loner();
    const wrong = [...four(me.t), person('c', 'CHILD', `Babu${me.t} Child`, 'MALE', { birthDateBs: '2070-13-01' })];
    await expect(send(me, wrong)).rejects.toMatchObject({ status: 400, response: { rowKey: 'c' } });
    const orphan = [person('ff', 'PARENT', `Gopal${me.t} Grand`, 'MALE', { of: { key: 'f' } })];
    await expect(send(me, orphan)).rejects.toMatchObject({ response: { rowKey: 'ff', errorCode: 'FAMILY_SENDING_PARENT_FIRST' } });
    const twice = [person('c', 'CHILD', `Same${me.t} Child`), person('d', 'CHILD', `same${me.t}  child`)];
    await expect(send(me, twice)).rejects.toMatchObject({ response: { rowKey: 'd', errorCode: 'FAMILY_SENDING_SAME_TWICE' } });
    await expect(send(me, [person('x', 'CHILD', '')])).rejects.toMatchObject({ response: { rowKey: 'x' } });
    expect(await rows(me)).toHaveLength(0);
  });

  it('holds the limits of single additions, all or nothing', async () => {
    const me = await loner();
    const children = (from: number, count: number) =>
      Array.from({ length: count }, (_, i) => person(`c${i}`, 'CHILD', `Kid${'abcdefghijklmnopqrstuvwxyz'[from + i]}${me.t} Child`));
    await expect(send(me, children(0, 13))).rejects.toMatchObject({ response: { errorCode: 'FAMILY_SENDING_TOO_MANY' } });
    await send(me, children(0, 12));
    // Eight more fit; the ninth is over, so none of these nine is kept.
    await expect(send(me, children(12, OPEN_ADDITION_LIMIT - 12 + 1))).rejects.toMatchObject(
      { status: 409, response: { errorCode: 'TOO_MANY_OPEN_ADDITIONS', rowKey: 'c8' } });
    expect(await rows(me)).toHaveLength(12);
  });

  it('gives a stranger and an unconfirmed newcomer nothing', async () => {
    const me = await loner();
    const other = await loner();
    const mine = await send(me, [person('f', 'PARENT', `Hari${me.t} Father`)]);
    const newcomer = { userId: await f.account({ fullName: 'New Comer' }, Role.REGISTERED_USER), personId: '' };
    await expect(send(newcomer, [person('f', 'PARENT', 'Nobody Father')])).rejects.toMatchObject(
      { status: 403, response: { errorCode: 'REQUESTER_NOT_LINKED' } });
    expect(await rows(newcomer)).toHaveLength(0);
    // Hanging a grandparent on somebody else's waiting person answers like one that does not exist.
    const onTheirs = (of: { requestId: string }) =>
      send(other, [person('ff', 'PARENT', `Spy${other.t} Grand`, 'MALE', { of })]);
    await expect(onTheirs({ requestId: mine.people[0].requestId! })).rejects.toMatchObject({ status: 404, response: { rowKey: 'ff' } });
    await expect(onTheirs({ requestId: randomUUID() })).rejects.toMatchObject({ status: 404 });
    // A hidden person and a missing one answer alike, as a target and as "that is them".
    const hidden = await f.person(`Hidden${other.t} Person`, { visibility: 'PRIVATE' });
    for (const personId of [hidden, randomUUID()]) {
      await expect(send(other, [{ key: 's', relation: 'SPOUSE', existingPersonId: personId }])).rejects.toMatchObject(
        { response: { errorCode: 'PERSON_NOT_FOUND', rowKey: 's' } });
      await expect(send(other, [person('ff', 'PARENT', `Spy${other.t} Grand`, 'MALE', { of: { personId } })])).rejects
        .toMatchObject({ status: 404 });
    }
    expect(await rows(other)).toHaveLength(0);
    await request(f.app.getHttpServer()).post('/change-requests/family-sending').send({}).expect(401);
  });

  it('a possible duplicate stops only its row and what hangs on it, and offers the person', async () => {
    const me = await loner();
    const { husband: twin } = await withMothersHusband(me, `Hari${me.t} Father`);
    const id = randomUUID();
    const first = await send(me, four(me.t), id);
    expect(first.people.map((p) => [p.key, p.status])).toEqual(
      [['f', 'DUPLICATE'], ['m', 'SENT'], ['ff', 'NEEDS_PARENT'], ['fm', 'NEEDS_PARENT']]);
    expect(first.people[0].candidates).toEqual([{ personId: twin, name: { en: `Hari${me.t} Father` }, birthYearBs: null }]);
    expect(await rows(me)).toHaveLength(1);

    const second = await send(me, four(me.t).map((p) => (p.key === 'f' ? { ...p, notTheSame: true } : p)), id);
    expect(second.people.map((p) => [p.key, p.status])).toEqual(
      [['f', 'SENT'], ['m', 'SENT'], ['ff', 'SENT'], ['fm', 'SENT']]);
    // As a single addition would: an admin looks at it.
    expect(second.people[0].confirmation).toBe('ADMIN');
    const stored = await rows(me);
    expect(stored).toHaveLength(4);
    expect(new Set(stored.map((r) => r.family_sending_id))).toEqual(new Set([id]));
    expect(byName(stored, `Hari${me.t} Father`).reason).toContain('somebody else');
  });

  it('a possible duplicate shows no year of birth of a living person', async () => {
    const me = await loner();
    const { husband } = await withMothersHusband(me, `Hari${me.t} Father`);
    const year = async (living: string) => {
      await f.db.query('UPDATE persons SET birth_year_bs = 2015, living_status = $2 WHERE id = $1', [husband, living]);
      return (await send(me, [person('f', 'PARENT', `Hari${me.t} Father`, 'MALE', { birthYearBs: 2015 })])).people[0].candidates?.[0].birthYearBs;
    };
    expect(await year('LIVING')).toBeNull();
    expect(await year('DECEASED')).toBe(2015);
  });

  it('a single request cannot name a hidden relative either; hidden and missing answer alike', async () => {
    const me = await loner();
    const hidden = await f.person(`Hidden${me.t} Relative`, { visibility: 'PRIVATE' });
    for (const [type, key] of [['ADD_PARENT', 'parentPersonId'], ['ADD_PARENT_LINK', 'parentId'],
      ['ADD_SPOUSE', 'spousePersonId'], ['ADD_CHILD', 'childPersonId']]) {
      for (const personId of [hidden, randomUUID()]) {
        await expect(cr.submitRequest(me.userId, {
          type, targetPersonId: me.personId, proposedChanges: { [key]: personId }, reason: 'Fictional request',
        } as never)).rejects.toMatchObject({ status: 404, response: { errorCode: ErrorCode.PERSON_NOT_FOUND } });
      }
    }
    expect(await rows(me)).toHaveLength(0);
  });

  it('"that is them" asks for the existing person and an admin decides', async () => {
    const me = await loner();
    const { husband } = await withMothersHusband(me, `Ram${me.t} Husband`);
    const result = await send(me, [{ key: 'f', relation: 'PARENT', existingPersonId: husband }]);
    expect(result.people[0]).toMatchObject({ status: 'SENT', confirmation: 'ADMIN' });
    expect((await rows(me))[0].proposed_changes).toEqual({ parentPersonId: husband });
    await expect(send(me, [{ key: 'c', relation: 'CHILD', existingPersonId: husband }])).rejects
      .toMatchObject({ response: { rowKey: 'c' } });
  });

  it('a grandparent can hang on a parent who has been waiting since before', async () => {
    const me = await loner();
    const first = await send(me, [person('f', 'PARENT', `Hari${me.t} Father`)]);
    const later = await send(me, [person('ff', 'PARENT', `Gopal${me.t} Grand`, 'MALE',
      { of: { requestId: first.people[0].requestId } })]);
    expect(later.people[0]).toMatchObject({ status: 'SENT', confirmation: 'FIRST' });
  });

  it('approve all does everyone, siblings on one person included', async () => {
    const me = await loner();
    const result = await send(me, four(me.t));
    const boss = await admin();
    const ids = result.people.slice(0, 2).map((p) => p.requestId!);
    const body = { requesterUserId: me.userId, sendingId: result.sendingId, ids };
    await expect(sending.approveAll(boss, { ...body, dryRun: true })).resolves.toMatchObject({ approved: false, approvable: true });
    expect(await named(`Hari${me.t} Father`)).toHaveLength(0);
    await expect(sending.approveAll(boss, body)).resolves.toMatchObject({ approved: true, approvable: true });
    expect(await named(`Hari${me.t} Father`)).toHaveLength(1);
    expect(await named(`Maya${me.t} Mother`)).toHaveLength(1);
    // The grandparents are asked for only now, and the two on one parent can both be approved.
    const [father] = await named(`Hari${me.t} Father`);
    const released = (await rows(me)).filter((r) => r.status === 'PENDING');
    expect(released.map((r) => r.target_person_id)).toEqual([father.id, father.id]);
    await expect(sending.approveAll(boss, { ...body, ids: released.map((r) => r.id) })).resolves.toMatchObject({ approved: true });
    expect(await named(`Gita${me.t} Grand`)).toHaveLength(1);
    // Asked again, it adds nobody again.
    await expect(sending.approveAll(boss, body)).resolves.toMatchObject({ approved: true });
    expect(await named(`Hari${me.t} Father`)).toHaveLength(1);
  });

  it('the parents of one sending can also be approved singly, one after the other', async () => {
    const me = await loner();
    const result = await send(me, four(me.t));
    const boss = await admin();
    for (const item of result.people.slice(0, 2)) {
      await cr.reviewRequest(item.requestId!, boss, { status: ChangeRequestStatus.APPROVED, reviewNotes: 'ok' });
    }
    expect(await named(`Maya${me.t} Mother`)).toHaveLength(1);
  });

  it('approve all does nothing when this admin may not approve one of them', async () => {
    const me = await loner();
    const elsewhere = (await f.db.query(
      "INSERT INTO branches (code, name_nepali, name_english) VALUES ($1,'अर्को','Other Branch') RETURNING id",
      [`B-${me.t}`])).rows[0].id as string;
    const { husband: away } = await withMothersHusband(me, `Away${me.t} Husband`);
    await f.db.query('UPDATE persons SET branch_id = $2 WHERE id = $1', [away, elsewhere]);
    const result = await send(me, [
      person('c', 'CHILD', `Babu${me.t} Child`),
      { key: 'f', relation: 'PARENT', existingPersonId: away },
    ]);
    const verifier = await admin(Role.BRANCH_ADMIN);
    const ids = result.people.map((p) => p.requestId!);
    const answer = await sending.approveAll(verifier, { requesterUserId: me.userId, sendingId: result.sendingId, ids });
    expect(answer).toMatchObject({ approved: false, approvable: false });
    expect(answer.requests.map((r) => r.approvable)).toEqual([true, false]);
    expect(answer.requests[1].reason).toContain('both branches');
    expect(await named(`Babu${me.t} Child`)).toHaveLength(0);
    expect((await rows(me)).map((r) => r.status)).toEqual(['PENDING', 'PENDING']);
    await cr.reviewRequest(ids[0], verifier, { status: ChangeRequestStatus.APPROVED, reviewNotes: 'ok' });
    expect(await named(`Babu${me.t} Child`)).toHaveLength(1);
  });

  it('approve all refuses other requests mixed in, and members', async () => {
    const me = await loner();
    const other = await loner();
    const a = await send(me, [person('f', 'PARENT', `Hari${me.t} Father`)]);
    const b = await send(other, [person('f', 'PARENT', `Hari${other.t} Father`)]);
    const boss = await admin();
    await expect(sending.approveAll(boss, {
      requesterUserId: me.userId, sendingId: a.sendingId, ids: [a.people[0].requestId, b.people[0].requestId],
    })).rejects.toMatchObject({ status: 400 });
    await request(f.app.getHttpServer()).post('/change-requests/family-sending/approve')
      .set('Authorization', `Bearer ${await f.token(me.userId)}`).send({}).expect(403);
    const listed = await cr.listRequests({ id: me.userId, roles: [Role.VERIFIED_MEMBER], roleAssignments: [] } as never);
    expect(listed.map((r) => r.familySendingId)).toEqual([a.sendingId]);
  });
});
