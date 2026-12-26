import { ChangeRequestType, Role } from '@kashyap/contracts';
import * as request from 'supertest';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { WaitingAdditionsService } from '../src/modules/change-requests/waiting-additions.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { NotificationInboxService } from '../src/modules/notifications/notification-inbox.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// PHONE-TEST-30: the server part of what the version 30 phone test found. Fictional people only.
describe('PHONE-TEST-30 server (PostgreSQL)', () => {
  let f: FamilyFixture;
  let cr: ChangeRequestsService;
  let adds: FamilyAddService;
  let waiting: WaitingAdditionsService;
  let inbox: NotificationInboxService;
  let dispatcher: NotificationDispatcherService;

  beforeAll(async () => {
    f = await familyFixture('phone_server_30');
    const get = <T>(type: new (...args: never[]) => T) => f.moduleRef.get<T>(type, { strict: false });
    cr = get(ChangeRequestsService);
    adds = get(FamilyAddService);
    waiting = get(WaitingAdditionsService);
    inbox = get(NotificationInboxService);
    dispatcher = get(NotificationDispatcherService);
  }, 180000);
  afterAll(async () => { if (f) await f.close(); });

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
  /** As rows from before relatives could say yes: with an admin, nobody told, and the record changed since. */
  const makeOld = async (requestId: string, targetPersonId: string) => {
    await f.db.query('UPDATE genealogy_change_requests SET relative_state = NULL, relative_expires_at = NULL WHERE id = $1', [requestId]);
    await f.db.query("DELETE FROM audit_outbox WHERE action = 'FAMILY_ADD_TO_CONFIRM' AND entity_id = $1", [requestId]);
    await f.db.query('UPDATE persons SET version = version + 1 WHERE id = $1', [targetPersonId]);
  };
  const notices = async (requestId: string) =>
    (await f.db.query("SELECT new_value->'recipientIds' AS ids FROM audit_outbox WHERE action = 'FAMILY_ADD_TO_CONFIRM' AND entity_id = $1 ORDER BY created_at", [requestId]))
      .rows.map((row: { ids: string[] }) => row.ids);
  const deliver = async (action: string, entityId: string) => {
    for (const row of (await f.db.query('SELECT * FROM audit_outbox WHERE action = $1 AND entity_id = $2', [action, entityId])).rows) {
      await dispatcher.processRecord(row);
    }
  };
  const lines = async (who: Member | { userId: string }, action: string) =>
    (await inbox.list(who.userId)).items.filter((item: any) => item.action === action) as any[];
  const dayPasses = (requestId: string) => f.db.query(
    "UPDATE audit_outbox SET created_at = created_at - INTERVAL '25 hours' WHERE action = 'FAMILY_ADD_TO_CONFIRM' AND entity_id = $1", [requestId]);

  describe('an older addition is asked in the relatives’ own lists (fault 1)', () => {
    it('whoever the sender’s list names sees it, with no reminder and no notice', async () => {
      const { father, mother, child } = await family('Olda');
      const made = await addGrandmother(child, father.personId, 'Testama Olda');
      await makeOld(made.id, father.personId);

      const [mine] = await waiting.mine(child.userId);
      expect(mine.canAsk?.map((who) => who.name.en).sort()).toEqual(['Olda Father', 'Olda Mother']);
      for (const reader of [father, mother]) {
        expect((await adds.toConfirm(reader.userId)).map((item) => item.id)).toEqual([made.id]);
      }
      expect(await adds.toConfirm(child.userId)).toEqual([]);
      // Looking tells nobody, so no wave of old notices.
      expect(await notices(made.id)).toEqual([]);

      expect((await adds.confirm(made.id, father.userId)).status).toBe('CONFIRMED');
      expect(await adds.toConfirm(mother.userId)).toEqual([]);
    });

    it('can be said not right, and one only an admin may decide is in nobody’s list', async () => {
      const { father, mother, child } = await family('Oldb');
      const made = await addGrandmother(child, father.personId, 'Testama Oldb');
      await makeOld(made.id, father.personId);
      await expect(adds.object(made.id, mother.userId)).resolves.toEqual({ status: 'SENT_TO_ADMIN' });
      expect(await adds.toConfirm(father.userId)).toEqual([]);

      const withheld = await addGrandmother(child, mother.personId, 'Testama Oldbe');
      await makeOld(withheld.id, mother.personId);
      await f.db.query("UPDATE genealogy_change_requests SET relative_state = 'ADMIN' WHERE id = $1", [withheld.id]);
      expect(await adds.toConfirm(father.userId)).toEqual([]);
      await expect(adds.confirm(withheld.id, father.userId)).rejects.toMatchObject({ status: 404 });
    });
  });

  describe('a reminder goes once a day to one person for one addition (fault 6)', () => {
    it('a repeat says when the next may go, and the sender’s list says it too', async () => {
      const { father, mother, child } = await family('Remi');
      const made = await addGrandmother(child, father.personId, 'Testama Remi');
      // Sending was that day's notice.
      const early = await adds.askRelativesAbout(made.id, child.userId, { personId: father.personId }).catch((error) => error);
      expect(early.getStatus()).toBe(409);
      expect(early.getResponse()).toMatchObject({ errorCode: 'REMIND_TOO_SOON' });
      expect(new Date(early.getResponse().after).getTime()).toBeGreaterThan(Date.now() + 23 * 3_600_000);
      expect(await notices(made.id)).toHaveLength(1);
      const [listed] = await waiting.mine(child.userId);
      expect(listed.canConfirm.map((who) => !!who.remindAfter)).toEqual([true, true]);

      await dayPasses(made.id);
      expect((await waiting.mine(child.userId))[0].canConfirm.map((who) => who.remindAfter)).toEqual([undefined, undefined]);
      const sent = await adds.askRelativesAbout(made.id, child.userId, { personId: father.personId });
      expect(sent).toMatchObject({ status: 'ASKED', sent: true });
      expect((await notices(made.id))[1]).toEqual([father.userId]);
      // The mother has not been reminded today: she is still free.
      expect(await adds.askRelativesAbout(made.id, child.userId, { personId: mother.personId })).toMatchObject({ sent: true });
      await deliver('FAMILY_ADD_TO_CONFIRM', made.id);
      expect((await lines(father, 'FAMILY_ADD_TO_CONFIRM')).length).toBeGreaterThan(0);
    });

    it('two taps at the same moment send one notice', async () => {
      const { father, mother, child } = await family('Tapp');
      const made = await addGrandmother(child, father.personId, 'Testama Tapp');
      await makeOld(made.id, father.personId);
      const both = await Promise.allSettled([
        adds.askRelativesAbout(made.id, child.userId, { personId: mother.personId }),
        adds.askRelativesAbout(made.id, child.userId, { personId: mother.personId }),
      ]);
      expect(both.map((answer) => answer.status).sort()).toEqual(['fulfilled', 'rejected']);
      const refused = both.find((answer) => answer.status === 'rejected') as PromiseRejectedResult;
      expect(refused.reason.getResponse()).toMatchObject({ errorCode: 'REMIND_TOO_SOON', after: expect.any(String) });
      expect(await notices(made.id)).toEqual([[mother.userId]]);
    });

    it('takes an older app’s empty request, and nobody who cannot say yes', async () => {
      const { father, child } = await family('Wire');
      const made = await addGrandmother(child, father.personId, 'Testama Wire');
      const stranger = await f.member('Wire Stranger');
      await expect(adds.askRelativesAbout(made.id, child.userId, { personId: stranger.personId })).rejects.toMatchObject({ status: 404 });
      await expect(adds.askRelativesAbout(made.id, child.userId, { personId: 'x' })).rejects.toMatchObject({ status: 400 });
      await dayPasses(made.id);
      const res = await request(f.app.getHttpServer()).post(`/change-requests/${made.id}/ask-relatives`)
        .set('Authorization', `Bearer ${await f.token(child.userId)}`).expect(201);
      expect(res.body).toMatchObject({ status: 'ASKED', sent: true });
      const again = await request(f.app.getHttpServer()).post(`/change-requests/${made.id}/ask-relatives`)
        .set('Authorization', `Bearer ${await f.token(child.userId)}`).expect(409);
      expect(again.body).toMatchObject({ errorCode: 'REMIND_TOO_SOON', after: expect.any(String) });
    });
  });

  describe('a notice says who was added, by whom and to whose record (fault 5)', () => {
    it('to the sender, with no other name standing over it', async () => {
      const { father, child } = await family('Name');
      const made = await addGrandmother(child, father.personId, 'Testama Name');
      await f.db.query(
        `INSERT INTO audit_outbox (action, entity_type, entity_id, actor_id, actor_role) VALUES ('CHANGE_REQUEST_SUBMITTED', 'CHANGE_REQUEST', $1, $2, 'MEMBER')`,
        [made.id, child.userId]);
      await deliver('CHANGE_REQUEST_SUBMITTED', made.id);
      const [line] = await lines(child, 'CHANGE_REQUEST_SUBMITTED');
      expect(line.messageEn).toBe('Your request to add Testama Name as a parent of Name Father was sent.');
      expect(line.messageNe).toBe('Name Fatherको आमाबुबाका रूपमा Testama Nameलाई थप्ने तपाईंको अनुरोध पठाइयो।');
      expect(line.subject).toBeUndefined();
      expect(line.subjectEn).toBeUndefined();
    });

    it('to the relative who answers and to the admin', async () => {
      const { father, mother, child } = await family('Asks');
      const made = await addGrandmother(child, father.personId, 'Testama Asks');
      await deliver('FAMILY_ADD_TO_CONFIRM', made.id);
      expect((await lines(mother, 'FAMILY_ADD_TO_CONFIRM'))[0].messageEn)
        .toBe('Asks Daughter wants to add Testama Asks as a parent of Asks Father. Please check.');
      const [own] = await lines(father, 'FAMILY_ADD_TO_CONFIRM');
      expect(own.messageEn).toBe('Asks Daughter wants to add Testama Asks as your parent. Please check.');
      expect(own.messageNe).toContain('तपाईंको आमाबुबाका रूपमा');

      const admin = await f.account(null, Role.SUPER_ADMIN);
      await adds.object(made.id, mother.userId);
      await deliver('FAMILY_ADD_FOR_ADMIN', made.id);
      expect((await lines({ userId: admin }, 'FAMILY_ADD_FOR_ADMIN'))[0].messageEn)
        .toBe('Asks Daughter asks to add Testama Asks as a parent of Asks Father. A family admin needs to check.');
    });
  });

  describe('after "Not right" (fault 7)', () => {
    it('the sender is told kindly what happens next, never by whom, and sees who decides now', async () => {
      const { father, mother, child } = await family('Kind');
      const admin = await f.member('Kind Admin', { visibility: 'VERIFIED_COMMUNITY' });
      await f.db.query('UPDATE user_roles SET role = $2 WHERE user_id = $1', [admin.userId, Role.SUPER_ADMIN]);
      const made = await addGrandmother(child, father.personId, 'Testama Kind');
      await adds.object(made.id, mother.userId);
      await deliver('FAMILY_ADD_OBJECTED', made.id);

      const [line] = await lines(child, 'FAMILY_ADD_OBJECTED');
      expect(line.messageEn).toBe('Your request to add Testama Kind as a parent of Kind Father is still waiting. '
        + 'A relative thought something may not be right, so a family admin will look at it next. You do not need to do anything.');
      expect(line.messageNe).toContain('व्यवस्थापकले हेर्नुहुनेछ');
      expect(line.destination).toBe('/change-requests');
      expect(JSON.stringify(line)).not.toContain('Kind Mother');
      for (const other of [mother, father]) expect(await lines(other, 'FAMILY_ADD_OBJECTED')).toEqual([]);

      const [mine] = await waiting.mine(child.userId) as any[];
      expect(mine).toMatchObject({ waitingFor: 'ADMIN', saidNotRight: true });
      expect(mine.admins).toContainEqual({ name: { en: 'Kind Admin' } });

      await cr.withdraw(made.id, child.userId);
      expect((await lines(child, 'FAMILY_ADD_OBJECTED'))[0].messageEn).toContain('is no longer waiting');
    });
  });

  describe('only a pair from the duplicates list is merged by the route', () => {
    it('refuses two people who are not an open pair and merges an open one', async () => {
      const admin = await f.account(null, Role.SUPER_ADMIN);
      const token = await f.token(admin);
      const stays = await f.person('Twin Fictional'), goes = await f.person('Twin Fictional');
      const merge = () => request(f.app.getHttpServer()).post('/genealogy/duplicates/merge').set('Authorization', `Bearer ${token}`)
        .send({ survivingPersonId: stays, mergedPersonId: goes, justificationReason: 'Fictional: one person twice',
          survivingPersonVersion: 1, mergedPersonVersion: 1 });
      expect((await merge()).body.errorCode).toBe('NOT_A_DUPLICATE_CANDIDATE');
      // Somebody said they are two people.
      await f.db.query(
        `INSERT INTO duplicate_candidates (person_a_id, person_b_id, confidence_score, detection_signals, status)
         VALUES ($1, $2, 0.9, '{}', 'NOT_A_DUPLICATE')`, [goes, stays]);
      expect((await merge()).status).toBe(409);
      await f.db.query("UPDATE duplicate_candidates SET status = 'DETECTED' WHERE person_a_id = $1", [goes]);
      expect((await merge()).status).toBe(201);
    });
  });
});
