import { ChangeRequestStatus, ChangeRequestType, Role } from '@kashyap/contracts';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { FamilyAddService, NOTICES_PER_DAY } from '../src/modules/change-requests/family-add.service';
import { FamilySendingService } from '../src/modules/change-requests/family-sending.service';
import { WaitingAdditionsService } from '../src/modules/change-requests/waiting-additions.service';
import { RelativeInvitationsService } from '../src/modules/claims/relative-invitations.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// INVITER-29: who brought a newcomer in by a family code may confirm their additions at once, but never by an
// invitation, where nobody else saw who joined. Admins and the sender are told.
// Fictional people only.
describe('INVITER-29 who confirms, and who is told (PostgreSQL)', () => {
  let f: FamilyFixture;
  let cr: ChangeRequestsService;
  let fam: FamilyAddService;

  beforeAll(async () => {
    process.env.RELATIVE_INVITES_ENABLED = 'true';
    f = await familyFixture('family_add_inviter');
    cr = f.moduleRef.get(ChangeRequestsService);
    fam = f.moduleRef.get(FamilyAddService, { strict: false });
  }, 120000);
  afterAll(async () => { delete process.env.RELATIVE_INVITES_ENABLED; if (f) await f.close(); });

  let n = 0;
  const tagNow = () => `Q${++n}${'abcdefghijklmnopqrstuvwxyz'[n % 26]}`;
  /** A father and mother with their adult daughter, all members. */
  const family = async () => {
    const tag = tagNow();
    const father = await f.member(`Dad${tag} Test`, { birth: '1960-01-01' });
    const mother = await f.member(`Mum${tag} Test`, { gender: 'FEMALE', birth: '1962-01-01' });
    const daughter = await f.member(`Daughter${tag} Test`, { gender: 'FEMALE', birth: '1990-01-01' });
    await f.spouses(father.personId, mother.personId);
    await f.parent(father.personId, daughter.personId);
    await f.parent(mother.personId, daughter.personId);
    return { father, mother, daughter, tag };
  };
  /** The committed link a join leaves: `made` names the account whose record was made by it. */
  const joined = async (parent: Member, child: Member, made: Member) => (await f.db.query(
    `INSERT INTO link_requests (parent_person_id, parent_account_id, child_account_id, proposer_account_id, proposer_relation,
       status, expires_at, created_person_id)
     VALUES ($1, $2, $3, $2, 'CHILD_OF_ME', 'committed', now() + interval '1 day', $4) RETURNING id`,
    [parent.personId, parent.userId, child.userId, made.personId])).rows[0].id as string;
  const submit = (who: Member, type: ChangeRequestType, targetPersonId: string, proposedChanges: Record<string, unknown>) =>
    cr.submitRequest(who.userId, { type, targetPersonId, proposedChanges, reason: 'Fictional family record' });
  const childOf = (who: Member, target: string, name: string) =>
    submit(who, ChangeRequestType.ADD_CHILD, target, { primaryNameEnglish: name, gender: 'MALE', birthYearBs: 2075 });
  const ids = async (who: Member) => (await fam.toConfirm(who.userId)).map((item) => item.id);
  const notFound = { status: 404, response: { errorCode: 'CHANGE_REQUEST_NOT_FOUND' } };
  const outbox = async (action: string, id: string) =>
    (await f.db.query('SELECT * FROM audit_outbox WHERE action = $1 AND entity_id = $2', [action, id])).rows;
  const dispatch = async (rows: unknown[]) => {
    const dispatcher = f.moduleRef.get(NotificationDispatcherService, { strict: false });
    for (const row of rows) await dispatcher.processRecord(row as never);
  };
  const inbox = async (userId: string, action: string) => (await f.db.query(
    'SELECT message, destination, outbox_id FROM notification_inbox WHERE recipient_user_id = $1 AND action = $2',
    [userId, action])).rows;
  const waiting = (who: Member) => f.moduleRef.get(WaitingAdditionsService, { strict: false }).mine(who.userId);

  describe('the person who brought someone in', () => {
    it('is told once, sees the card and confirms on the first day; the newcomer cannot confirm theirs', async () => {
      const { father, mother, daughter, tag } = await family();
      await joined(father, daughter, daughter);
      const hers = await childOf(daughter, daughter.personId, `Nati${tag} One`);
      expect(hers.confirmation).toBe('RELATIVE');
      const told = await outbox('FAMILY_ADD_TO_CONFIRM', hers.id);
      expect(told).toHaveLength(1);
      expect(told[0].new_value.recipientIds.sort()).toEqual([father.userId, mother.userId].sort());
      await dispatch(told);
      await dispatch(told);
      expect(await inbox(father.userId, 'FAMILY_ADD_TO_CONFIRM')).toHaveLength(1);
      expect(await ids(father)).toContain(hers.id);

      // The other way round nothing changed: she has only just come in.
      const his = await childOf(father, father.personId, `Bhai${tag} Two`);
      expect((await outbox('FAMILY_ADD_TO_CONFIRM', his.id))[0].new_value.recipientIds).toEqual([mother.userId]);
      expect(await ids(daughter)).not.toContain(his.id);
      await expect(fam.confirm(his.id, daughter.userId)).rejects.toMatchObject(notFound);
      await expect(fam.object(his.id, daughter.userId)).rejects.toMatchObject(notFound);

      // What each is told about who can say yes follows the same rule.
      const [mineHers] = await waiting(daughter);
      expect(mineHers.canConfirm.map((p) => p.personId)).toContain(father.personId);
      const [mineHis] = await waiting(father);
      expect(mineHis.canConfirm.map((p) => p.personId)).toEqual([mother.personId]);

      await expect(fam.confirm(hers.id, father.userId)).resolves.toEqual({ status: 'CONFIRMED' });
    });

    it('is worked out from the record made by the join, not from who is parent or child', async () => {
      const { father, daughter, tag } = await family();
      // The father's record was the one made by this join, so he is the newcomer.
      await joined(father, daughter, father);
      const his = await childOf(father, father.personId, `Ulto${tag} One`);
      await expect(fam.confirm(his.id, daughter.userId)).resolves.toEqual({ status: 'CONFIRMED' });
      const hers = await childOf(daughter, daughter.personId, `Ulto${tag} Two`);
      await expect(fam.confirm(hers.id, father.userId)).rejects.toMatchObject(notFound);
    });

    it('the newcomer may confirm after seven days, or once the link was looked at and kept', async () => {
      const { father, daughter, tag } = await family();
      const link = await joined(father, daughter, daughter);
      const first = await childOf(father, father.personId, `Saat${tag} One`);
      await expect(fam.confirm(first.id, daughter.userId)).rejects.toMatchObject(notFound);
      await f.db.query("UPDATE link_requests SET updated_at = now() - interval '8 days' WHERE id = $1", [link]);
      await expect(fam.confirm(first.id, daughter.userId)).resolves.toEqual({ status: 'CONFIRMED' });

      await f.db.query('UPDATE link_requests SET updated_at = now() WHERE id = $1', [link]);
      const second = await childOf(father, father.personId, `Aath${tag} Two`);
      await expect(fam.confirm(second.id, daughter.userId)).rejects.toMatchObject(notFound);
      await f.db.query("INSERT INTO link_samples (link_request_id, status, review_deadline_at) VALUES ($1, 'kept', now())", [link]);
      await expect(fam.confirm(second.id, daughter.userId)).resolves.toEqual({ status: 'CONFIRMED' });
    });

    it('stays blocked both ways when the made record is not the one the account stands on', async () => {
      const { father, daughter, tag } = await family();
      const link = await joined(father, daughter, daughter);
      // As after a merge: the account no longer stands on the record the join made.
      await f.db.query('UPDATE link_requests SET created_person_id = $2 WHERE id = $1', [link, await f.person('Merged Away')]);
      const hers = await childOf(daughter, daughter.personId, `Merge${tag} One`);
      await expect(fam.confirm(hers.id, father.userId)).rejects.toMatchObject(notFound);
      const his = await childOf(father, father.personId, `Merge${tag} Two`);
      await expect(fam.confirm(his.id, daughter.userId)).rejects.toMatchObject(notFound);
    });

    it('is still stopped by a block either way', async () => {
      const { father, daughter, tag } = await family();
      await joined(father, daughter, daughter);
      const hers = await childOf(daughter, daughter.personId, `Rok${tag} One`);
      for (const [a, b] of [[father, daughter], [daughter, father]]) {
        await f.db.query('INSERT INTO chat_blocks (blocker_id, blocked_id) VALUES ($1, $2)', [a.userId, b.userId]);
        expect(await ids(father)).not.toContain(hers.id);
        await expect(fam.confirm(hers.id, father.userId)).rejects.toMatchObject(notFound);
        await f.db.query('DELETE FROM chat_blocks WHERE blocker_id = $1', [a.userId]);
      }
    });

    it('confirms many at once from one "send the close family" of the newcomer', async () => {
      const { father, mother, daughter, tag } = await family();
      await f.db.query('DELETE FROM spouse_links WHERE person_id = $1', [mother.personId]);
      await f.db.query('DELETE FROM parent_links WHERE parent_id = $1', [mother.personId]);
      await joined(father, daughter, daughter);
      const sending = f.moduleRef.get(FamilySendingService, { strict: false });
      const sent = await sending.send(daughter.userId, {
        sendingId: '0f8fad5b-d9cb-469f-a165-70867728950e',
        people: [
          { key: 'c1', relation: 'CHILD', primaryNameEnglish: `Sabai${tag} One`, gender: 'MALE' },
          { key: 'c2', relation: 'CHILD', primaryNameEnglish: `Arko${tag} Two`, gender: 'FEMALE' },
        ],
      });
      expect(sent.people.map((p) => p.confirmation)).toEqual(['RELATIVE', 'RELATIVE']);
      const list = sent.people.map((p) => p.requestId!);
      expect((await ids(father)).sort()).toEqual([...list].sort());
      const many = await f.moduleRef.get(WaitingAdditionsService, { strict: false }).confirmMany(father.userId, { ids: list });
      expect(many.results.map((r) => r.status)).toEqual(['CONFIRMED', 'CONFIRMED']);
    });

    it('a join by invitation link: neither ever confirms for the other, and another relative does', async () => {
      const tag = tagNow();
      const daughter = await f.member(`Beti${tag} Test`, { gender: 'FEMALE', birth: '1990-01-01' });
      const fatherPerson = await f.person(`Bua${tag} Test`, { birth: '1960-01-01' });
      await f.parent(fatherPerson, daughter.personId);
      const fatherId = await f.account(null, Role.REGISTERED_USER);
      await f.db.query('INSERT INTO account_email_identities(email,user_id) VALUES($1,$2)', [`${tag.toLowerCase()}@example.test`, fatherId]);
      await f.moduleRef.get(ProfileService, { strict: false }).completePersonalProfile(
        fatherId, { fullName: `Bua${tag} Test`, nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1960-01-01' } });
      const invitations = f.moduleRef.get(RelativeInvitationsService, { strict: false });
      const actor = (id: string, personId?: string) => ({
        id, personId, roles: [Role.VERIFIED_MEMBER], roleAssignments: [{ role: Role.VERIFIED_MEMBER, branchId: f.branchId }], branchIds: [f.branchId],
      }) as never;
      const issued = await invitations.issue(actor(daughter.userId, daughter.personId), { personId: fatherPerson });
      await invitations.answer(actor(fatherId), { token: issued.link.split('#')[1], isMe: true });
      await invitations.confirm(actor(daughter.userId, daughter.personId), issued.id, { isThem: true });
      const father = { userId: fatherId, personId: fatherPerson };
      // One person could hold both accounts, on the first day or a year later.
      const alone = await childOf(daughter, daughter.personId, `Eklai${tag} One`);
      expect(alone.confirmation).toBe('ADMIN');
      const son = await f.member(`Chhora${tag} Test`, { birth: '1992-01-01' });
      await f.parent(fatherPerson, son.personId);
      const his = await childOf(father, fatherPerson, `Nimta${tag} Two`);
      const hers = await childOf(daughter, daughter.personId, `Pachhi${tag} Three`);
      for (const age of ['0 days', '400 days']) {
        await f.db.query('UPDATE relative_invitations SET decided_at = now() - $2::interval WHERE id = $1', [issued.id, age]);
        for (const [request, viewer] of [[his, daughter], [hers, father]] as const) {
          expect(await ids(viewer)).not.toContain(request.id);
          await expect(fam.confirm(request.id, viewer.userId)).rejects.toMatchObject(notFound);
          await expect(fam.object(request.id, viewer.userId)).rejects.toMatchObject(notFound);
        }
      }
      expect((await outbox('FAMILY_ADD_TO_CONFIRM', hers.id))[0].new_value.recipientIds).toEqual([son.userId]);
      await expect(fam.confirm(his.id, son.userId)).resolves.toEqual({ status: 'CONFIRMED' });
      // An invited account that moved to a new one for the same person still counts as the inviter's.
      await f.db.query('UPDATE relative_invitations SET inviter_user_id = $2 WHERE id = $1', [issued.id, son.userId]);
      await expect(fam.confirm(hers.id, father.userId)).rejects.toMatchObject(notFound);
    });
  });

  describe('family admins', () => {
    const ACTION = 'FAMILY_ADD_FOR_ADMIN';
    let other: string;
    const staff = async (role: Role, branchId: string | null, personId?: string) => {
      const id = await f.account(null, Role.REGISTERED_USER);
      await f.db.query('INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, $2, $3)', [id, role, branchId]);
      if (personId) await f.link(id, personId);
      return id;
    };
    const as = (id: string, role: Role, branchId: string | null) =>
      ({ id, roles: [role], roleAssignments: [{ role, branchId }], branchIds: branchId ? [branchId] : [] }) as never;
    /** A second birth mother, which only an admin may decide. */
    const forAdmin = async () => {
      const { father, mother, daughter, tag } = await family();
      const request = await submit(daughter, ChangeRequestType.ADD_PARENT, daughter.personId,
        { primaryNameEnglish: `Second${tag} Mother`, gender: 'FEMALE' });
      expect(request.confirmation).toBe('ADMIN');
      return { father, mother, daughter, request, tag };
    };

    beforeAll(async () => {
      other = (await f.db.query(
        "INSERT INTO branches (code, name_nepali, name_english) VALUES ('B-FAM2','अर्को','Other Branch') RETURNING id")).rows[0].id;
    });
    beforeEach(async () => {
      await f.db.query("DELETE FROM user_roles WHERE role IN ('SUPER_ADMIN', 'BRANCH_ADMIN', 'BRANCH_VERIFIER')");
    });

    it('tells only those who may decide it, once, without names', async () => {
      const head = await staff(Role.SUPER_ADMIN, null);
      const admin = await staff(Role.BRANCH_ADMIN, f.branchId);
      const verifier = await staff(Role.BRANCH_VERIFIER, f.branchId);
      const elsewhere = await staff(Role.BRANCH_ADMIN, other);
      const { father, daughter, request, tag } = await forAdmin();
      // Her father is an admin here too, but may not decide about his own daughter.
      await f.db.query("INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, 'BRANCH_ADMIN', $2)", [father.userId, f.branchId]);
      const second = await submit(daughter, ChangeRequestType.ADD_PARENT, daughter.personId,
        { primaryNameEnglish: `Third${tag} Mother`, gender: 'FEMALE' });

      const first = await outbox(ACTION, request.id);
      expect(first).toHaveLength(1);
      expect(first[0].new_value.recipientIds.sort()).toEqual([head, admin, verifier].sort());
      const later = await outbox(ACTION, second.id);
      expect(later[0].new_value.recipientIds).not.toContain(father.userId);

      await dispatch(first);
      await dispatch(first);
      for (const id of [head, admin, verifier]) {
        const lines = await inbox(id, ACTION);
        expect(lines).toHaveLength(1);
        expect(lines[0].destination).toBe('/change-requests');
        expect(lines[0].message).not.toContain(tag);
      }
      for (const id of [elsewhere, father.userId, daughter.userId]) expect(await inbox(id, ACTION)).toHaveLength(0);

      // The same people the review itself lets in.
      const review = { status: ChangeRequestStatus.REJECTED, reviewNotes: 'no' } as never;
      await expect(cr.reviewRequest(request.id, as(elsewhere, Role.BRANCH_ADMIN, other), review)).rejects.toMatchObject({ status: 403 });
      await expect(cr.reviewRequest(second.id, as(father.userId, Role.BRANCH_ADMIN, f.branchId), review)).rejects.toMatchObject({ status: 403 });
      await expect(cr.reviewRequest(request.id, as(verifier, Role.BRANCH_VERIFIER, f.branchId), review)).resolves.toBeTruthy();
    });

    it('without a branch only the main admin is told, the only one who can open the request', async () => {
      const head = await staff(Role.SUPER_ADMIN, null);
      const admin = await staff(Role.BRANCH_ADMIN, f.branchId);
      const { daughter, tag } = await forAdmin();
      await f.db.query('UPDATE persons SET branch_id = NULL WHERE id = $1', [daughter.personId]);
      const request = await submit(daughter, ChangeRequestType.ADD_PARENT, daughter.personId,
        { primaryNameEnglish: `Fourth${tag} Mother`, gender: 'FEMALE' });
      const [line] = await outbox(ACTION, request.id);
      expect(line.new_value.recipientIds).toEqual([head]);
      expect(line.new_value.recipientIds).not.toContain(admin);
    });

    it('is told when a relative says "not right" and when a confirmation is referred', async () => {
      const admin = await staff(Role.BRANCH_ADMIN, f.branchId);
      const a = await family();
      const objected = await childOf(a.daughter, a.daughter.personId, `Obj${a.tag} One`);
      expect(await outbox(ACTION, objected.id)).toHaveLength(0);
      await fam.object(objected.id, a.father.userId);
      await fam.object(objected.id, a.father.userId);
      const told = await outbox(ACTION, objected.id);
      expect(told).toHaveLength(1);
      expect(told[0].new_value.recipientIds).toEqual([admin]);
      await dispatch(told);
      expect(await inbox(admin, ACTION)).toHaveLength(1);
      expect(await inbox(a.daughter.userId, ACTION)).toHaveLength(0);

      const referred = await childOf(a.daughter, a.daughter.personId, `Ref${a.tag} Two`);
      await f.db.query('UPDATE persons SET version = version + 1 WHERE id = $1', [a.daughter.personId]);
      await expect(fam.confirm(referred.id, a.father.userId)).resolves.toEqual({ status: 'NEEDS_ADMIN' });
      expect(await outbox(ACTION, referred.id)).toHaveLength(1);
    });

    it('is told when no relative could confirm it, and once when nobody answered in time', async () => {
      const admin = await staff(Role.BRANCH_ADMIN, f.branchId);
      const tag = tagNow();
      const alone = await f.member(`Alone${tag} Test`, { birth: '1980-01-01' });
      const none = await childOf(alone, alone.personId, `Eklo${tag} One`);
      expect(none.confirmation).toBe('ADMIN');
      expect((await outbox(ACTION, none.id))[0].new_value.recipientIds).toEqual([admin]);

      const a = await family();
      const silent = await childOf(a.daughter, a.daughter.personId, `Chup${a.tag} One`);
      await (fam as any).tellAdminsOfExpired(); // eslint-disable-line @typescript-eslint/no-explicit-any
      expect(await outbox(ACTION, silent.id)).toHaveLength(0);
      await f.db.query("UPDATE genealogy_change_requests SET relative_expires_at = now() - interval '1 minute' WHERE id = $1", [silent.id]);
      await (fam as any).tellAdminsOfExpired(); // eslint-disable-line @typescript-eslint/no-explicit-any
      await (fam as any).tellAdminsOfExpired(); // eslint-disable-line @typescript-eslint/no-explicit-any
      expect(await outbox(ACTION, silent.id)).toHaveLength(1);
    });

    it('is not flooded, and a switched-off notice stays off', async () => {
      const admin = await staff(Role.BRANCH_ADMIN, f.branchId);
      const quiet = await staff(Role.BRANCH_ADMIN, f.branchId);
      await f.db.query('INSERT INTO notification_preferences (user_id, workflow_enabled) VALUES ($1, FALSE)', [quiet]);
      const { request } = await forAdmin();
      await dispatch(await outbox(ACTION, request.id));
      expect(await inbox(quiet, ACTION)).toHaveLength(0);
      expect(await inbox(admin, ACTION)).toHaveLength(1);

      await f.db.query(
        `INSERT INTO audit_outbox (action, entity_type, entity_id, actor_id, actor_role, new_value)
         SELECT $1, 'CHANGE_REQUEST', gen_random_uuid()::text, 'fictional', 'MEMBER', jsonb_build_object('recipientIds', jsonb_build_array($2::text))
           FROM generate_series(1, $3)`, [ACTION, admin, NOTICES_PER_DAY]);
      const next = await forAdmin();
      expect((await outbox(ACTION, next.request.id))[0].new_value.recipientIds).toEqual([quiet]);
    });
  });
});
