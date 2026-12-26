import { ChangeRequestType, Role } from '@kashyap/contracts';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { WaitingAdditionsService } from '../src/modules/change-requests/waiting-additions.service';
import { LinkService } from '../src/modules/genealogy';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// PHONE-FIX-30: what the version 29 phone test found. Fictional people only.
describe('PHONE-FIX-30 (PostgreSQL)', () => {
  let f: FamilyFixture;
  let cr: ChangeRequestsService;
  let adds: FamilyAddService;
  let waiting: WaitingAdditionsService;
  let links: LinkService;
  let inbox: NotificationInboxService;
  let dispatcher: NotificationDispatcherService;

  beforeAll(async () => {
    f = await familyFixture('phone_fix_30');
    const get = <T>(type: new (...args: never[]) => T) => f.moduleRef.get<T>(type, { strict: false });
    cr = get(ChangeRequestsService);
    adds = get(FamilyAddService);
    waiting = get(WaitingAdditionsService);
    links = get(LinkService);
    inbox = get(NotificationInboxService);
    dispatcher = get(NotificationDispatcherService);
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  const actor = (userId: string) => ({ id: userId, roles: [Role.VERIFIED_MEMBER], roleAssignments: [] } as any);

  /** A father, a mother and their grown daughter: either parent can say yes to the father's mother. */
  const family = async (tag: string) => {
    const father = await f.member(`${tag} Father`, { birth: '1955-01-01' });
    const mother = await f.member(`${tag} Mother`, { gender: 'FEMALE', birth: '1958-01-01' });
    const child = await f.member(`${tag} Daughter`, { gender: 'FEMALE', birth: '1985-01-01' });
    await f.spouses(father.personId, mother.personId);
    await f.parent(father.personId, child.personId);
    await f.parent(mother.personId, child.personId);
    return { father, mother, child };
  };
  const addGrandmother = (who: Member, target: string, name: string) => cr.submitRequest(who.userId, {
    type: ChangeRequestType.ADD_PARENT, targetPersonId: target, reason: 'Fictional family record',
    proposedChanges: { primaryNameEnglish: name, gender: 'FEMALE' },
  });
  const deliver = async (action: string, entityId: string) => {
    for (const row of (await f.db.query('SELECT * FROM audit_outbox WHERE action = $1 AND entity_id = $2', [action, entityId])).rows) {
      await dispatcher.processRecord(row);
    }
  };
  const lines = async (who: Member | { userId: string }, action: string) =>
    (await inbox.list(who.userId)).items.filter((item: any) => item.action === action) as any[];

  it('a notice that asks names who and whom, and says calmly when it was taken back', async () => {
    const { father, mother, child } = await family('Alpha');
    const request = await addGrandmother(child, father.personId, 'Testama Alpha');
    await deliver('FAMILY_ADD_TO_CONFIRM', request.id);
    for (const reader of [father, mother]) {
      const [line] = await lines(reader, 'FAMILY_ADD_TO_CONFIRM');
      expect(line.messageEn).toBe(`Alpha Daughter wants to add Testama Alpha ${reader === father ? 'as your parent' : 'as a parent of Alpha Father'}. Please check.`);
      expect(line.settled).toBeUndefined();
    }
    await cr.withdraw(request.id, child.userId);
    for (const reader of [father, mother]) {
      const [line] = await lines(reader, 'FAMILY_ADD_TO_CONFIRM');
      expect(line.messageEn).toBe('This request was taken back. You do not need to do anything.');
      expect(line.messageNe).toContain('फिर्ता लिइयो');
      expect(line.settled).toBe(true);
      expect(JSON.stringify(line)).not.toContain('Testama');
    }
  });

  it('says it was answered to everybody else who was asked', async () => {
    const { father, mother, child } = await family('Beta');
    const request = await addGrandmother(child, father.personId, 'Testama Beta');
    await deliver('FAMILY_ADD_TO_CONFIRM', request.id);
    await adds.confirm(request.id, father.userId);
    const [line] = await lines(mother, 'FAMILY_ADD_TO_CONFIRM');
    expect(line.messageEn).toBe('This has already been answered. You do not need to do anything.');
  });

  it('a reader who may no longer say yes is told nothing about who was to be added', async () => {
    const { father, mother, child } = await family('Gamma');
    const request = await addGrandmother(child, father.personId, 'Testama Gamma');
    await deliver('FAMILY_ADD_TO_CONFIRM', request.id);
    await f.db.query('INSERT INTO chat_blocks (blocker_id, blocked_id) VALUES ($1, $2)', [mother.userId, child.userId]);
    const [line] = await lines(mother, 'FAMILY_ADD_TO_CONFIRM');
    expect(line.messageEn).toBe('This is no longer waiting for your answer. You do not need to do anything.');
    expect(JSON.stringify(line)).not.toContain('Testama');
  });

  it('a family admin’s notice and a connection request are settled the same way', async () => {
    const admin = await f.account(null, Role.SUPER_ADMIN);
    const me = await f.member('Delta Sender');
    const stranger = await f.person('Delta Elsewhere', { visibility: 'PUBLIC' });
    const add = await cr.submitRequest(me.userId, {
      type: ChangeRequestType.ADD_CHILD, targetPersonId: stranger, proposedChanges: { primaryNameEnglish: 'Testbaby Delta' }, reason: 'Fictional',
    });
    await deliver('FAMILY_ADD_FOR_ADMIN', add.id);
    expect((await lines({ userId: admin }, 'FAMILY_ADD_FOR_ADMIN'))[0].settled).toBeUndefined();
    await cr.withdraw(add.id, me.userId);
    expect((await lines({ userId: admin }, 'FAMILY_ADD_FOR_ADMIN'))[0].messageEn).toContain('taken back');

    const father = await f.member('Delta Father', { birth: '1955-01-01', visibility: 'PUBLIC' });
    const child = await f.member('Delta Daughter', { birth: '1985-01-01' });
    const link = await links.propose(actor(child.userId), { targetPersonId: father.personId, relation: 'PARENT_OF_ME' });
    expect((await lines(father, 'LINK_REQUEST_PROPOSED'))[0].settled).toBeUndefined();
    await links.withdraw(actor(child.userId), link.id);
    expect((await lines(father, 'LINK_REQUEST_PROPOSED'))[0].messageEn)
      .toBe('This request was taken back. You do not need to do anything.');
  });

  it('a connection the tree already has closes by itself; another stays open', async () => {
    const father = await f.member('Eps Father', { birth: '1955-01-01', visibility: 'PUBLIC' });
    const child = await f.member('Eps Child', { birth: '1985-01-01' });
    const elder = await f.member('Eps Other', { birth: '1955-01-01', visibility: 'PUBLIC' });
    const other = await f.member('Eps Second', { birth: '1985-01-01' });
    const left = await links.propose(actor(child.userId), { targetPersonId: father.personId, relation: 'PARENT_OF_ME' });
    const open = await links.propose(actor(other.userId), { targetPersonId: elder.personId, relation: 'PARENT_OF_ME' });
    await f.parent(father.personId, child.personId);

    const mine = (await links.listMine(actor(father.userId))).incoming.find((row) => row.id === left.id)!;
    expect(mine).toMatchObject({ status: 'withdrawn', alreadyConnected: true });
    expect((await links.listMine(actor(child.userId))).outgoing[0]).toMatchObject({ status: 'withdrawn', alreadyConnected: true });
    expect((await links.listMine(actor(other.userId))).outgoing[0]).toMatchObject({ id: open.id, status: 'proposed' });
    expect((await f.db.query('SELECT status FROM link_requests WHERE id = $1', [left.id])).rows[0].status).toBe('withdrawn');
    expect((await lines(father, 'LINK_REQUEST_PROPOSED'))[0].messageEn).toContain('no longer waiting');
  });

  it('an older addition waits in the relatives’ lists; they get a notice only when its sender asks', async () => {
    const { father, mother, child } = await family('Zeta');
    const request = await addGrandmother(child, father.personId, 'Parbati Kumari');
    // As rows from before relatives could say yes: with an admin, nobody told, and the record changed since.
    await f.db.query('UPDATE genealogy_change_requests SET relative_state = NULL, relative_expires_at = NULL WHERE id = $1', [request.id]);
    await f.db.query("DELETE FROM audit_outbox WHERE action = 'FAMILY_ADD_TO_CONFIRM' AND entity_id = $1", [request.id]);
    await f.db.query('UPDATE persons SET version = version + 1 WHERE id = $1', [father.personId]);

    const [before] = await waiting.mine(child.userId);
    expect(before).toMatchObject({ waitingFor: 'ADMIN', canConfirm: [] });
    expect(before.canAsk?.map((who) => who.name.en).sort()).toEqual(['Zeta Father', 'Zeta Mother']);
    expect((await adds.toConfirm(father.userId)).map((item) => item.id)).toEqual([request.id]);
    // Looking changes nothing and tells nobody.
    expect((await f.db.query("SELECT 1 FROM audit_outbox WHERE action = 'FAMILY_ADD_TO_CONFIRM' AND entity_id = $1", [request.id])).rowCount).toBe(0);

    await expect(adds.askRelativesAbout(request.id, mother.userId)).rejects.toMatchObject({ status: 404 });
    await adds.askRelativesAbout(request.id, child.userId);
    await expect(adds.askRelativesAbout(request.id, child.userId)).rejects.toMatchObject({ status: 409 });
    expect((await f.db.query("SELECT 1 FROM audit_outbox WHERE action = 'FAMILY_ADD_TO_CONFIRM' AND entity_id = $1", [request.id])).rowCount).toBe(1);
    const [after] = await waiting.mine(child.userId);
    expect(after.waitingFor).toBe('RELATIVE');
    expect(after.canAsk).toBeUndefined();
    expect((await adds.confirm(request.id, father.userId)).status).toBe('CONFIRMED');
  });

  it('offers nobody for an addition that only an admin may decide', async () => {
    const me = await f.member('Eta Sender');
    const stranger = await f.person('Eta Stranger', { visibility: 'PUBLIC' });
    const request = await cr.submitRequest(me.userId, {
      type: ChangeRequestType.ADD_CHILD, targetPersonId: stranger, proposedChanges: { primaryNameEnglish: 'Testbaby Eta' }, reason: 'Fictional',
    });
    const [item] = await waiting.mine(me.userId);
    expect(item.canAsk).toBeUndefined();
    await expect(adds.askRelativesAbout(request.id, me.userId)).rejects.toMatchObject({ status: 404 });
  });
});
