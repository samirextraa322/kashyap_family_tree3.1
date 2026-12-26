import { ChangeRequestStatus, ChangeRequestType, Role } from '@kashyap/contracts';
import * as request from 'supertest';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { WaitingAdditionsService } from '../src/modules/change-requests/waiting-additions.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// FILL-TREE: a member's own waiting additions, and relatives hung on them. Fictional people only.
describe('FILL-TREE (PostgreSQL)', () => {
  let f: FamilyFixture;
  let cr: ChangeRequestsService;
  let fam: FamilyAddService;
  let waiting: WaitingAdditionsService;

  beforeAll(async () => {
    f = await familyFixture('fill_tree');
    cr = f.moduleRef.get(ChangeRequestsService);
    fam = f.moduleRef.get(FamilyAddService, { strict: false });
    waiting = f.moduleRef.get(WaitingAdditionsService, { strict: false });
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  let n = 0;
  /** A mother with two adult children, all members. The father is missing. */
  const family = async () => {
    const tag = 'abcdefghijklmnopqrstuvwxyz'[n++].repeat(3);
    const mother = await f.member(`Mum${tag} Test`, { gender: 'FEMALE', birth: '1962-01-01' });
    const son = await f.member(`Son${tag} Test`, { birth: '1988-01-01' });
    const daughter = await f.member(`Daughter${tag} Test`, { gender: 'FEMALE', birth: '1990-01-01' });
    for (const child of [son, daughter]) await f.parent(mother.personId, child.personId);
    return { mother, son, daughter, tag };
  };
  const reason = 'Fictional family record';
  const submit = (who: Member, type: ChangeRequestType, targetPersonId: string, proposedChanges: Record<string, unknown>) =>
    cr.submitRequest(who.userId, { type, targetPersonId, proposedChanges, reason });
  const onto = (who: Member, type: ChangeRequestType, waitsForRequestId: string, proposedChanges: Record<string, unknown>) =>
    cr.submitRequest(who.userId, { type, waitsForRequestId, proposedChanges, reason });
  const father = (who: Member, name: string) => submit(who, ChangeRequestType.ADD_PARENT, who.personId, {
    primaryNameEnglish: name, gender: 'MALE', livingStatus: 'DECEASED', birthYearBs: 2015,
  });
  const old = (name: string, gender = 'MALE') => ({ primaryNameEnglish: name, gender, livingStatus: 'DECEASED', birthYearBs: 1990 });
  const row = async (id: string) =>
    (await f.db.query('SELECT status, relative_state, closed_because, target_person_id FROM genealogy_change_requests WHERE id = $1', [id])).rows[0];
  const people = async (name: string) =>
    (await f.db.query('SELECT p.* FROM persons p JOIN person_names n ON n.person_id = p.id WHERE n.full_name = $1', [name])).rows;
  const actor = (who: Member) => ({ id: who.userId, roles: [Role.VERIFIED_MEMBER], roleAssignments: [] } as never);
  const admin = async () => {
    const id = await f.account(null, Role.SUPER_ADMIN);
    return { id, roles: [Role.SUPER_ADMIN], roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: f.branchId }] } as never;
  };

  it('shows waiting additions to the member who asked, and to nobody else', async () => {
    const { mother, son, daughter } = await family();
    const stranger = await f.member('Stranger Aaa');
    const first = await father(son, 'Dhruba Waiting');
    const second = await onto(son, ChangeRequestType.ADD_PARENT, first.id, old('Elder Waiting'));
    expect(second).toMatchObject({ status: 'ON_HOLD', confirmation: 'FIRST', waitsForRequestId: first.id });

    const mine = await waiting.mine(son.userId);
    expect(mine).toMatchObject([
      { id: first.id, type: 'ADD_PARENT', personId: son.personId, waitsForRequestId: null, name: { en: 'Dhruba Waiting' }, waitingFor: 'RELATIVE' },
      { id: second.id, type: 'ADD_PARENT', personId: null, waitsForRequestId: first.id, name: { en: 'Elder Waiting' }, waitingFor: 'FIRST', canConfirm: [] },
    ]);
    // Those who can say yes, named because the asker sees them.
    expect(mine[0].canConfirm.map((person) => person.personId).sort()).toEqual([mother.personId, daughter.personId].sort());
    expect(Object.keys(mine[0].canConfirm[0]).sort()).toEqual(['name', 'personId', 'remindAfter']);

    // Another member, a close relative and the person asked: not in their list, their tree, or by its number.
    const server = f.app.getHttpServer();
    for (const other of [stranger, mother, daughter]) {
      expect(await waiting.mine(other.userId)).toEqual([]);
      const auth = `Bearer ${await f.token(other.userId)}`;
      const own = await request(server).get('/change-requests/my-waiting').set('Authorization', auth).expect(200);
      expect(own.body).toEqual([]);
      const tree = await request(server)
        .get(`/genealogy/people/${other.personId}/tree?ancestorGenerations=3&descendantGenerations=3`).set('Authorization', auth).expect(200);
      expect(JSON.stringify(tree.body)).not.toContain('Waiting');
      await expect(cr.getRequestById(second.id, actor(other))).rejects.toMatchObject({ status: 404 });
      expect(JSON.stringify(await cr.listRequests(actor(other)))).not.toContain('Waiting');
    }
    // The one asked sees only what is theirs to confirm: the first, not what hangs on it.
    expect((await fam.toConfirm(daughter.userId)).map((item) => item.id)).toEqual([first.id]);
    await expect(fam.confirm(second.id, daughter.userId)).rejects.toMatchObject({ status: 404 });
    // An admin has nothing to decide about it yet, so does not see it either.
    const boss = await admin();
    await expect(cr.getRequestById(second.id, boss)).rejects.toMatchObject({ status: 404 });
    expect((await cr.listRequests(boss)).map((item) => item.id)).not.toContain(second.id);
    await request(server).get('/change-requests/my-waiting').expect(401);
  });

  it('never names a relative the asker may not see', async () => {
    const { mother, son, daughter } = await family();
    await f.db.query("UPDATE persons SET profile_visibility = 'PRIVATE' WHERE id = $1", [daughter.personId]);
    await father(son, 'Hemanta Waiting');
    const [mine] = await waiting.mine(son.userId);
    expect(mine.waitingFor).toBe('RELATIVE');
    expect(mine.canConfirm.map((person) => person.personId)).toEqual([mother.personId]);
  });

  it('a grandparent on a waiting parent enters the tree only after the parent, by a confirmation of its own', async () => {
    const { mother, son, daughter } = await family();
    const first = await father(son, 'Bishnu Parent');
    const second = await onto(son, ChangeRequestType.ADD_PARENT, first.id, old('Chandra Grand'));
    const third = await onto(son, ChangeRequestType.ADD_SPOUSE, second.id, old('Durga Grand', 'FEMALE'));
    expect(await people('Bishnu Parent')).toHaveLength(0);

    await expect(fam.confirm(first.id, daughter.userId)).resolves.toEqual({ status: 'CONFIRMED' });
    const [parent] = await people('Bishnu Parent');
    expect(await people('Chandra Grand')).toHaveLength(0);
    expect(await row(second.id)).toMatchObject({ status: 'PENDING', relative_state: 'OPEN', target_person_id: parent.id });
    expect(await row(third.id)).toMatchObject({ status: 'ON_HOLD', target_person_id: null });
    // The relatives are asked now, and only now.
    expect((await f.db.query("SELECT 1 FROM audit_outbox WHERE action = 'FAMILY_ADD_TO_CONFIRM' AND entity_id = $1", [second.id])).rowCount).toBe(1);

    // The same closeness rule as for anyone: the sister is three steps from her brother's father, the mother two.
    expect(await fam.toConfirm(daughter.userId)).toEqual([]);
    expect((await fam.toConfirm(mother.userId)).map((item) => item.id)).toEqual([second.id]);
    await expect(fam.confirm(second.id, mother.userId)).resolves.toEqual({ status: 'CONFIRMED' });
    const [grand] = await people('Chandra Grand');
    expect((await f.db.query('SELECT 1 FROM parent_links WHERE parent_id = $1 AND child_id = $2', [grand.id, parent.id])).rowCount).toBe(1);
    // Two steps up is not the asker's own close family: an admin decides, as for anyone in the tree.
    expect(await row(third.id)).toMatchObject({ status: 'PENDING', target_person_id: grand.id });
    expect((await waiting.mine(son.userId)).find((item) => item.id === third.id)).toMatchObject({ waitingFor: 'ADMIN', personId: grand.id });
  });

  it('an admin who approves the first also sets the next on its way', async () => {
    const { son } = await family();
    const first = await father(son, 'Eknath Parent');
    const second = await onto(son, ChangeRequestType.ADD_PARENT, first.id, old('Falgun Grand'));
    await cr.reviewRequest(first.id, await admin(), { status: ChangeRequestStatus.APPROVED, reviewNotes: 'ok' });
    const [parent] = await people('Eknath Parent');
    expect(await row(second.id)).toMatchObject({ status: 'PENDING', relative_state: 'OPEN', target_person_id: parent.id });
  });

  it('closes what hangs on a refused or taken back one, all the way down, and allows asking again', async () => {
    const { son, daughter } = await family();
    const first = await father(son, 'Gopi Parent');
    const second = await onto(son, ChangeRequestType.ADD_PARENT, first.id, old('Harka Grand'));
    const third = await onto(son, ChangeRequestType.ADD_PARENT, second.id, old('Indra Great'));
    await cr.withdraw(first.id, son.userId);
    for (const id of [second.id, third.id]) {
      expect(await row(id)).toMatchObject({ status: 'WITHDRAWN', closed_because: 'FIRST_TAKEN_BACK' });
    }
    expect(await waiting.mine(son.userId)).toEqual([]);
    await expect(onto(son, ChangeRequestType.ADD_PARENT, second.id, old('Late Great'))).rejects.toMatchObject({
      status: 409, response: { errorCode: 'WAITING_PERSON_CLOSED' },
    });

    const again = await father(son, 'Gopi Parent');
    const held = await onto(son, ChangeRequestType.ADD_PARENT, again.id, old('Harka Grand'));
    await cr.reviewRequest(again.id, await admin(), { status: ChangeRequestStatus.REJECTED, reviewNotes: 'Fictional' });
    const own = await cr.getRequestById(held.id, actor(son));
    expect(own).toMatchObject({ status: 'WITHDRAWN', closedBecause: 'FIRST_REFUSED' });
    expect(await people('Harka Grand')).toHaveLength(0);

    // The grandparent was never refused, so a new, different parent may bring them along by the ordinary way.
    const other = await father(daughter, 'Jagat Parent');
    const next = await onto(daughter, ChangeRequestType.ADD_PARENT, other.id, old('Harka Grand'));
    await fam.confirm(other.id, son.userId);
    expect(await row(next.id)).toMatchObject({ status: 'PENDING', relative_state: 'OPEN' });
  });

  it('refuses hanging on somebody else’s, on one already added, and on an existing person, without saying more', async () => {
    const { mother, son, daughter } = await family();
    const first = await father(son, 'Kiran Parent');
    const unknown = '00000000-0000-4000-8000-000000000000';
    const answers = await Promise.all([first.id, unknown].map((id) =>
      onto(daughter, ChangeRequestType.ADD_PARENT, id, old('Outside Grand')).catch((error) => [error.status, error.response])));
    expect(answers[0]).toEqual(answers[1]);
    expect((answers[0] as [number])[0]).toBe(404);

    await expect(onto(son, ChangeRequestType.ADD_PARENT, first.id, { parentPersonId: mother.personId })).rejects.toMatchObject({ status: 400 });
    await expect(onto(son, ChangeRequestType.EDIT_PERSON, first.id, { occupation: 'x' })).rejects.toMatchObject({ status: 400 });
    await expect(cr.submitRequest(son.userId, {
      type: ChangeRequestType.ADD_PARENT, targetPersonId: son.personId, waitsForRequestId: first.id, proposedChanges: old('Both Ways'), reason,
    })).rejects.toMatchObject({ status: 400 });
    await onto(son, ChangeRequestType.ADD_PARENT, first.id, old('Twice Grand'));
    await expect(onto(son, ChangeRequestType.ADD_PARENT, first.id, old(' twice  GRAND'))).rejects.toMatchObject({
      response: { errorCode: 'ADDITION_ALREADY_WAITING' },
    });
    await fam.confirm(first.id, daughter.userId);
    await expect(onto(son, ChangeRequestType.ADD_PARENT, first.id, old('Late Grand'))).rejects.toMatchObject({
      response: { errorCode: 'WAITING_PERSON_ADDED' },
    });
  });

  it('counts them in the limit of twenty', async () => {
    const { son } = await family();
    const first = await father(son, 'Lalit Parent');
    for (let i = 0; i < 19; i++) {
      await onto(son, ChangeRequestType.ADD_CHILD, first.id, { primaryNameEnglish: `Many${String.fromCharCode(65 + i)} Child` });
    }
    const over = { status: 409, response: { errorCode: 'TOO_MANY_OPEN_ADDITIONS' } };
    await expect(onto(son, ChangeRequestType.ADD_CHILD, first.id, { primaryNameEnglish: 'One Toomany' })).rejects.toMatchObject(over);
    await expect(submit(son, ChangeRequestType.ADD_CHILD, son.personId, { primaryNameEnglish: 'One Toomany' })).rejects.toMatchObject(over);
  });

  it('makes the child-protection and repeat checks when each is really added', async () => {
    const { mother, son, daughter } = await family();
    const first = await submit(son, ChangeRequestType.ADD_SPOUSE, son.personId, { primaryNameEnglish: 'Maya Spouse', gender: 'FEMALE', livingStatus: 'LIVING', birthYearBs: 2046 });
    const child = await onto(son, ChangeRequestType.ADD_CHILD, first.id, { primaryNameEnglish: 'Nani Small', gender: 'FEMALE', birthYearBs: 2076 });
    const repeat = await onto(son, ChangeRequestType.ADD_PARENT, first.id, old('Omkar Hidden'));
    // Appears in the tree only after it was asked for, and the asker cannot see them.
    await f.person('Omkar Hidden', { birth: null, birthYearBs: 1990, visibility: 'PRIVATE', living: 'DECEASED' });
    await expect(fam.confirm(first.id, daughter.userId)).resolves.toEqual({ status: 'CONFIRMED' });
    await expect(waiting.confirmMany(mother.userId, { ids: [child.id, repeat.id] })).resolves.toEqual({
      results: [{ id: child.id, status: 'CONFIRMED' }, { id: repeat.id, status: 'NEEDS_ADMIN' }],
    });
    expect((await people('Nani Small'))[0].is_minor_protected).toBe(true);
    expect(await people('Omkar Hidden')).toHaveLength(1);
  });

  it('one yes for several: each keeps its own answer, and one failing does not lose the others', async () => {
    const { mother, son, daughter } = await family();
    const stranger = await f.member('Stranger Bbb');
    const ok = await father(son, 'Prem Parent');
    const gone = await submit(son, ChangeRequestType.ADD_CHILD, son.personId, { primaryNameEnglish: 'Quick Child', gender: 'MALE' });
    const last = await submit(son, ChangeRequestType.ADD_CHILD, son.personId, { primaryNameEnglish: 'Rita Child', gender: 'FEMALE' });
    const theirs = await submit(mother, ChangeRequestType.ADD_CHILD, mother.personId, { primaryNameEnglish: 'Suman Child', gender: 'MALE' });
    const list = await fam.toConfirm(daughter.userId);
    // Together for one asker, apart for another, and without an account or person number.
    expect(list.map((item) => item.group)).toEqual([1, 1, 1, 2]);
    expect(list.map((item) => item.id)).toEqual([ok.id, gone.id, last.id, theirs.id]);
    await cr.withdraw(gone.id, son.userId);

    const spy = jest.spyOn(fam, 'confirm').mockRejectedValueOnce(new Error('Fictional failure'));
    const answer = await waiting.confirmMany(daughter.userId, { ids: [theirs.id, ok.id, gone.id, last.id, ok.id] });
    spy.mockRestore();
    expect(answer.results).toEqual([
      { id: theirs.id, status: 'FAILED' }, { id: ok.id, status: 'CONFIRMED' },
      { id: gone.id, status: 'NOT_WAITING' }, { id: last.id, status: 'CONFIRMED' },
    ]);
    expect(await people('Prem Parent')).toHaveLength(1);
    expect(await people('Rita Child')).toHaveLength(1);
    expect(await people('Quick Child')).toHaveLength(0);
    expect(await row(theirs.id)).toMatchObject({ status: 'PENDING', relative_state: 'OPEN' });

    // Somebody who may not confirm gets the answer for an unknown one, and adds nobody.
    await expect(waiting.confirmMany(stranger.userId, { ids: [theirs.id, '00000000-0000-4000-8000-000000000000'] })).resolves.toEqual({
      results: [{ id: theirs.id, status: 'NOT_WAITING' }, { id: '00000000-0000-4000-8000-000000000000', status: 'NOT_WAITING' }],
    });
    await expect(waiting.confirmMany(son.userId, { ids: [] })).rejects.toMatchObject({ status: 400 });
    await expect(waiting.confirmMany(son.userId, { ids: ['nonsense'] })).rejects.toMatchObject({ status: 400 });
  });

  it('leaves nobody waiting for a person who was taken back at the same moment', async () => {
    const { son } = await family();
    for (let i = 0; i < 5; i++) {
      const first = await father(son, `Tek${'abcde'[i]} Parent`);
      const middle = await onto(son, ChangeRequestType.ADD_PARENT, first.id, old('Uttam Grand'));
      await Promise.allSettled([
        cr.withdraw(first.id, son.userId),
        onto(son, ChangeRequestType.ADD_PARENT, middle.id, old('Vishnu Great')),
      ]);
      expect((await waiting.mine(son.userId))).toEqual([]);
    }
  });
});
