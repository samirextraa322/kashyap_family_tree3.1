import { ChangeRequestStatus, ChangeRequestType, Role } from '@kashyap/contracts';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { WaitingAdditionsService } from '../src/modules/change-requests/waiting-additions.service';
import { NotificationDispatcherService } from '../src/modules/notifications/notification-dispatcher.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// FAMILY-ADD part 2: a second close relative confirms a new family member. Fictional people only.
describe('FAMILY-ADD relative confirmation (PostgreSQL)', () => {
  let f: FamilyFixture;
  let cr: ChangeRequestsService;
  let fam: FamilyAddService;

  beforeAll(async () => {
    f = await familyFixture('family_add_confirm');
    cr = f.moduleRef.get(ChangeRequestsService);
    fam = f.moduleRef.get(FamilyAddService, { strict: false });
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  let n = 0;
  /** A father and mother with two adult children, all members. */
  const family = async () => {
    const tag = `F${++n}${'abcdefghijklmnopqrstuvwxyz'[n % 26]}`;
    const father = await f.member(`Dad${tag} Test`, { birth: '1960-01-01' });
    const mother = await f.member(`Mum${tag} Test`, { gender: 'FEMALE', birth: '1962-01-01' });
    const son = await f.member(`Son${tag} Test`, { birth: '1988-01-01' });
    const daughter = await f.member(`Daughter${tag} Test`, { gender: 'FEMALE', birth: '1990-01-01' });
    await f.spouses(father.personId, mother.personId);
    for (const child of [son, daughter]) {
      await f.parent(father.personId, child.personId);
      await f.parent(mother.personId, child.personId);
    }
    return { father, mother, son, daughter, tag };
  };
  const submit = (who: Member, type: ChangeRequestType, targetPersonId: string, proposedChanges: Record<string, unknown>) =>
    cr.submitRequest(who.userId, { type, targetPersonId, proposedChanges, reason: 'Fictional family record' });
  const grandmother = (who: Member, father: Member, name: string) =>
    submit(who, ChangeRequestType.ADD_PARENT, father.personId, {
      primaryNameEnglish: name, gender: 'FEMALE', livingStatus: 'DECEASED', birthYearBs: 1995,
    });
  const ids = async (who: Member) => (await fam.toConfirm(who.userId)).map((item) => item.id);
  const notFound = { status: 404, response: { errorCode: 'CHANGE_REQUEST_NOT_FOUND', message: 'Change request not found' } };
  const state = async (id: string) =>
    (await f.db.query('SELECT status, relative_state FROM genealogy_change_requests WHERE id = $1', [id])).rows[0];
  const people = async (name: string) =>
    (await f.db.query('SELECT p.* FROM persons p JOIN person_names n ON n.person_id = p.id WHERE n.full_name = $1', [name])).rows;
  const admin = async () => {
    const id = await f.account(null, Role.SUPER_ADMIN);
    return { id, roles: [Role.SUPER_ADMIN], roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: f.branchId }] } as never;
  };

  it('a sibling confirms once; the same code applies it and everyone is told', async () => {
    const { father, mother, son, daughter } = await family();
    const request = await grandmother(son, father, 'Parvati Old');
    expect(request).toMatchObject({ confirmation: 'RELATIVE' });
    expect(await ids(son)).not.toContain(request.id);
    const [item] = (await fam.toConfirm(daughter.userId)).filter((i) => i.id === request.id);
    expect(Object.keys(item).sort()).toEqual(
      ['birthYearBs', 'group', 'id', 'livingStatus', 'personName', 'requesterName', 'targetIsYou', 'targetName', 'type']);
    expect(item).toMatchObject({ personName: { en: 'Parvati Old' }, birthYearBs: 1995, livingStatus: 'DECEASED' });

    const toTell = (await f.db.query(
      "SELECT * FROM audit_outbox WHERE action = 'FAMILY_ADD_TO_CONFIRM' AND entity_id = $1", [request.id])).rows[0];
    expect(toTell.new_value.recipientIds.sort()).toEqual([father.userId, mother.userId, daughter.userId].sort());
    const dispatcher = f.moduleRef.get(NotificationDispatcherService, { strict: false });
    await dispatcher.processRecord(toTell);
    const notice = await f.db.query(
      "SELECT recipient_user_id, message, destination FROM notification_inbox WHERE action = 'FAMILY_ADD_TO_CONFIRM' AND outbox_id = $1",
      [toTell.id]);
    expect(notice.rows).toHaveLength(3);
    expect(notice.rows[0].destination).toBe('/link-requests');
    expect(notice.rows[0].message).not.toContain('Parvati');

    await expect(fam.confirm(request.id, daughter.userId)).resolves.toEqual({ status: 'CONFIRMED' });
    await expect(fam.confirm(request.id, mother.userId)).resolves.toEqual({ status: 'ALREADY_DONE' });
    const [person] = await people('Parvati Old');
    expect(person).toMatchObject({
      living_status: 'DECEASED', birth_year_bs: 1995, birth_date_ad: null, created_via: 'proposal',
      birth_source: 'self_reported', is_minor_protected: false, profile_visibility: 'VERIFIED_COMMUNITY',
    });
    expect((await f.db.query('SELECT trust FROM parent_links WHERE parent_id = $1 AND child_id = $2',
      [person.id, father.personId])).rows).toEqual([{ trust: 'mutual_consent' }]);
    expect(await state(request.id)).toEqual({ status: 'APPROVED', relative_state: 'CONFIRMED' });

    const done = (await f.db.query(
      "SELECT * FROM audit_outbox WHERE action = 'CHANGE_REQUEST_CONFIRMED_BY_RELATIVE' AND entity_id = $1", [request.id])).rows[0];
    expect(done.new_value.confirmedBy).toBe('RELATIVE');
    await dispatcher.processRecord(done);
    expect((await f.db.query('SELECT recipient_user_id FROM notification_inbox WHERE outbox_id = $1', [done.id])).rows)
      .toEqual([{ recipient_user_id: son.userId }]);
    const own = await cr.getRequestById(request.id, { id: son.userId, roles: [Role.VERIFIED_MEMBER], roleAssignments: [] } as never);
    expect(own.reviewedByUserId).toBeUndefined();
    expect(JSON.stringify(own)).not.toContain(daughter.userId);
  });

  it('names whoever can confirm in both languages, primary or not', async () => {
    const { father, son, tag } = await family();
    // As seeded records are kept: the Nepali name is the primary one, the English one is not.
    await f.db.query("UPDATE person_names SET is_primary = FALSE WHERE person_id = $1 AND language = 'en'", [father.personId]);
    await f.db.query(
      `INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary)
       VALUES ($1, 'ne', 'बुबा', 'नमूना', 'बुबा नमूना', TRUE)`, [father.personId]);
    await expect(fam.names(f.db as never, father.personId)).resolves.toEqual({ ne: 'बुबा नमूना', en: `Dad${tag} Test` });
    await grandmother(son, father, 'Bishnu Old');
    const [waiting] = await f.moduleRef.get(WaitingAdditionsService, { strict: false }).mine(son.userId);
    expect(waiting.canConfirm.find((person) => person.personId === father.personId)?.name)
      .toEqual({ ne: 'बुबा नमूना', en: `Dad${tag} Test` });
  });

  it('two relatives confirming at once add one person', async () => {
    const { father, mother, son, daughter } = await family();
    const request = await grandmother(son, father, 'Ganga Old');
    const results = await Promise.all([fam.confirm(request.id, daughter.userId), fam.confirm(request.id, mother.userId)]);
    expect(results.map((r) => r.status).sort()).toEqual(['ALREADY_DONE', 'CONFIRMED']);
    expect(await people('Ganga Old')).toHaveLength(1);
  });

  it('refuses the requester, strangers, three steps away, children, unlinked and blocked members alike', async () => {
    const { father, mother, son, daughter } = await family();
    const stranger = await f.member('Stranger Person');
    const child = await f.member('Little Member', { birth: '2015-01-01' });
    await f.parent(son.personId, child.personId);
    const far = await f.member('Far Relative', { birth: '1990-01-01' });
    const between = await f.person('Between Person', { birth: '1975-01-01' });
    const between2 = await f.person('Second Between', { birth: '1990-01-01' });
    await f.parent(father.personId, between);
    await f.parent(between, between2);
    await f.parent(between2, far.personId);
    const request = await grandmother(son, father, 'Laxmi Old');
    await f.db.query('INSERT INTO chat_blocks (blocker_id, blocked_id) VALUES ($1, $2)', [mother.userId, son.userId]);
    const unlinked = await f.account(null, Role.REGISTERED_USER);

    for (const userId of [son.userId, stranger.userId, child.userId, far.userId, unlinked, mother.userId]) {
      expect((await fam.toConfirm(userId)).map((i) => i.id)).not.toContain(request.id);
      await expect(fam.confirm(request.id, userId)).rejects.toMatchObject(notFound);
      await expect(fam.object(request.id, userId)).rejects.toMatchObject(notFound);
    }
    await expect(fam.confirm('00000000-0000-4000-8000-000000000000', daughter.userId)).rejects.toMatchObject(notFound);
    await expect(fam.confirm('nonsense', daughter.userId)).rejects.toMatchObject(notFound);
    expect(await people('Laxmi Old')).toHaveLength(0);

    // A requester who is not close to the person has no relative route.
    await expect(submit(stranger, ChangeRequestType.ADD_CHILD, father.personId, { primaryNameEnglish: 'Outside Claim', gender: 'MALE' })).rejects.toMatchObject({ status: 404 });
    const outside = await submit(far, ChangeRequestType.ADD_CHILD, father.personId, { primaryNameEnglish: 'Outside Claim', gender: 'MALE' });
    expect(outside).toMatchObject({ confirmation: 'ADMIN' });
    expect(await ids(daughter)).not.toContain(outside.id);
  });

  it('after "not right" only an admin can finish it, and nobody is named', async () => {
    const { father, mother, son, daughter } = await family();
    const request = await grandmother(son, father, 'Radha Old');
    await expect(fam.object(request.id, daughter.userId)).resolves.toEqual({ status: 'SENT_TO_ADMIN' });
    await expect(fam.object(request.id, daughter.userId)).resolves.toEqual({ status: 'SENT_TO_ADMIN' });
    await expect(fam.confirm(request.id, mother.userId)).rejects.toMatchObject(notFound);
    expect(await ids(mother)).not.toContain(request.id);
    const own = await cr.getRequestById(request.id, { id: son.userId, roles: [Role.VERIFIED_MEMBER], roleAssignments: [] } as never);
    expect(own).toMatchObject({ status: 'PENDING', confirmation: 'ADMIN' });
    expect(JSON.stringify(own)).not.toContain(daughter.userId);
    // Sending it again does not go round the objection.
    await expect(grandmother(son, father, 'Radha Again')).resolves.toMatchObject({ confirmation: 'ADMIN' });
    await cr.reviewRequest(request.id, await admin(), { status: ChangeRequestStatus.APPROVED, reviewNotes: 'ok' });
    expect((await people('Radha Old'))[0]).toMatchObject({ birth_year_bs: 1995, created_via: 'admin_direct' });
  });

  it('expires back to admin review', async () => {
    const { father, son, daughter } = await family();
    const request = await grandmother(son, father, 'Sushila Old');
    await f.db.query("UPDATE genealogy_change_requests SET relative_expires_at = now() - interval '1 minute' WHERE id = $1", [request.id]);
    expect(await ids(daughter)).not.toContain(request.id);
    await expect(fam.confirm(request.id, daughter.userId)).rejects.toMatchObject(notFound);
    const own = await cr.getRequestById(request.id, { id: son.userId, roles: [Role.VERIFIED_MEMBER], roleAssignments: [] } as never);
    expect(own).toMatchObject({ status: 'PENDING', confirmation: 'ADMIN' });
  });

  it('a similar person the requester can see is said plainly; a hidden one only stops it at confirmation', async () => {
    const { father, son, daughter } = await family();
    await f.person('Kamala Visible', { gender: 'FEMALE', birth: null, birthYearBs: 1995, visibility: 'PUBLIC', living: 'DECEASED' });
    const seen = await grandmother(son, father, 'Kamala Visible');
    expect(seen).toMatchObject({ confirmation: 'ADMIN', similarPersonExists: true });
    expect(await ids(daughter)).not.toContain(seen.id);

    const other = await family();
    await f.person('Devaki Hidden', { gender: 'FEMALE', birth: null, birthYearBs: 1995, visibility: 'PRIVATE', living: 'DECEASED' });
    const unseen = await grandmother(other.son, other.father, 'Devaki Hidden');
    expect(unseen).toMatchObject({ confirmation: 'RELATIVE' });
    expect(unseen).not.toHaveProperty('similarPersonExists');
    await expect(fam.confirm(unseen.id, other.daughter.userId)).resolves.toEqual({ status: 'NEEDS_ADMIN' });
    expect(await people('Devaki Hidden')).toHaveLength(1);
    expect(await state(unseen.id)).toEqual({ status: 'PENDING', relative_state: 'ADMIN' });
  });

  it('sends a second birth parent of the same kind, a second spouse, impossible ages and other changes to an admin', async () => {
    const { father, son, daughter } = await family();
    const admins = [
      await submit(daughter, ChangeRequestType.ADD_PARENT, son.personId, { primaryNameEnglish: 'Rival Father', gender: 'MALE' }),
      await submit(son, ChangeRequestType.ADD_SPOUSE, father.personId, { primaryNameEnglish: 'Second Wife', gender: 'FEMALE' }),
      await submit(son, ChangeRequestType.ADD_CHILD, father.personId, { primaryNameEnglish: 'Too Old', gender: 'MALE', birthYearBs: 2005 }),
    ];
    for (const request of admins) expect(request).toMatchObject({ confirmation: 'ADMIN' });
    const others = [
      await submit(son, ChangeRequestType.EDIT_PERSON, father.personId, { occupation: 'Fictional' }),
      await submit(son, ChangeRequestType.REMOVE_PARENT_LINK, son.personId, { parentPersonId: father.personId }),
      await submit(son, ChangeRequestType.ADD_CHILD, father.personId, { childPersonId: daughter.personId }),
    ];
    for (const request of [...admins, ...others]) {
      expect(await ids(daughter)).not.toContain(request.id);
      await expect(fam.confirm(request.id, father.userId)).rejects.toMatchObject(notFound);
    }
  });

  it('protects a new child who is or may be under 18, and siblings’ requests do not make each other stale', async () => {
    const { father, son, daughter } = await family();
    const first = await submit(son, ChangeRequestType.ADD_CHILD, son.personId, { primaryNameEnglish: 'Small Child', gender: 'MALE', birthYearBs: 2075 });
    const second = await submit(son, ChangeRequestType.ADD_CHILD, son.personId, { primaryNameEnglish: 'Tiny Sister', gender: 'FEMALE' });
    await expect(fam.confirm(first.id, daughter.userId)).resolves.toEqual({ status: 'CONFIRMED' });
    await expect(fam.confirm(second.id, father.userId)).resolves.toEqual({ status: 'CONFIRMED' });
    expect((await people('Small Child'))[0].is_minor_protected).toBe(true);
    expect((await people('Tiny Sister'))[0]).toMatchObject({ is_minor_protected: true, birth_year_bs: null, birth_date_ad: null });
  });

  it('a newcomer just brought in by a link cannot confirm the account that brought them', async () => {
    const { father, son, daughter } = await family();
    await f.db.query(
      `INSERT INTO link_requests (parent_person_id, parent_account_id, child_account_id, proposer_account_id, proposer_relation,
         status, expires_at, created_person_id)
       VALUES ($1, $2, $3, $2, 'CHILD_OF_ME', 'committed', now() + interval '1 day', $4)`,
      [son.personId, son.userId, daughter.userId, daughter.personId]);
    const request = await grandmother(son, father, 'Indira Old');
    await expect(fam.confirm(request.id, daughter.userId)).rejects.toMatchObject(notFound);
    await f.db.query("UPDATE link_requests SET updated_at = now() - interval '8 days' WHERE child_account_id = $1", [daughter.userId]);
    await expect(fam.confirm(request.id, daughter.userId)).resolves.toEqual({ status: 'CONFIRMED' });
  });

  it('a member someone else gives a spouse must confirm it themselves', async () => {
    const { father, son, daughter } = await family();
    const request = await submit(son, ChangeRequestType.ADD_SPOUSE, daughter.personId, { primaryNameEnglish: 'Claimed Husband', gender: 'MALE' });
    expect(request).toMatchObject({ confirmation: 'RELATIVE' });
    expect(await ids(father)).not.toContain(request.id);
    await expect(fam.confirm(request.id, father.userId)).rejects.toMatchObject(notFound);
    await expect(fam.confirm(request.id, daughter.userId)).resolves.toEqual({ status: 'CONFIRMED' });
  });

  it('after thirty confirmed additions in a month the next one goes to an admin', async () => {
    const { father, son, daughter } = await family();
    await f.db.query(
      `INSERT INTO genealogy_change_requests (target_person_id, requester_user_id, request_type, status, base_version,
         proposed_changes, reason, relative_state, relative_decided_at)
       SELECT $1, $2, 'ADD_CHILD', 'APPROVED', 1, '{}', 'Fictional', 'CONFIRMED', now() FROM generate_series(1, 30)`,
      [son.personId, son.userId]);
    const request = await grandmother(son, father, 'Yamuna Old');
    await expect(fam.confirm(request.id, daughter.userId)).resolves.toEqual({ status: 'NEEDS_ADMIN' });
    expect(await people('Yamuna Old')).toHaveLength(0);
  });

  it('refuses the same person asked for twice while the first is waiting', async () => {
    const { son, father } = await family();
    const first = await submit(son, ChangeRequestType.ADD_CHILD, son.personId, { primaryNameEnglish: 'Twice Test' });
    await expect(submit(son, ChangeRequestType.ADD_CHILD, son.personId, { primaryNameEnglish: ' twice  TEST ' }))
      .rejects.toMatchObject({ status: 409, response: { errorCode: 'ADDITION_ALREADY_WAITING' } });
    // Someone else's request, another relation, and asking again after withdrawing all still work.
    await submit(father, ChangeRequestType.ADD_CHILD, son.personId, { primaryNameEnglish: 'Twice Test' });
    await cr.withdraw(first.id, son.userId);
    await submit(son, ChangeRequestType.ADD_CHILD, son.personId, { primaryNameEnglish: 'Twice Test' });
  });

  it('keeps at most 20 open additions for one member', async () => {
    const { son } = await family();
    for (let i = 0; i < 20; i++) {
      await submit(son, ChangeRequestType.ADD_CHILD, son.personId, { primaryNameEnglish: `Many${String.fromCharCode(65 + i)} Child` });
    }
    await expect(submit(son, ChangeRequestType.ADD_CHILD, son.personId, { primaryNameEnglish: 'One Toomany' }))
      .rejects.toMatchObject({ status: 409, response: { errorCode: 'TOO_MANY_OPEN_ADDITIONS' } });
  });
});
