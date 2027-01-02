import { randomUUID } from 'crypto';
import { ChangeRequestStatus, ChangeRequestType, ErrorCode, Role } from '@kashyap/contracts';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { ChangeReviewQueueService } from '../src/modules/change-requests/change-review-queue.service';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { FamilySendingService } from '../src/modules/change-requests/family-sending.service';
import { AloneDecisionsService } from '../src/modules/claims/alone-decisions.service';
import { DuplicateService } from '../src/modules/genealogy/duplicate.service';
import { additionReviewers } from '../src/database/repositories/addition-reviewers';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';
import { duringTreeChange } from './helpers/tree-change';

// PARENTS-92: a child added with both parents (real PostgreSQL). Made-up people only.
describe('PARENTS-92: a child with both parents', () => {
  let f: FamilyFixture;
  let cr: ChangeRequestsService;
  let fam: FamilyAddService;
  let queue: ChangeReviewQueueService;

  beforeAll(async () => {
    f = await familyFixture('parents_92');
    cr = f.moduleRef.get(ChangeRequestsService);
    fam = f.moduleRef.get(FamilyAddService, { strict: false });
    queue = f.moduleRef.get(ChangeReviewQueueService, { strict: false });
  }, 120000);
  afterAll(async () => { if (f) await f.close(); });

  let n = 0;
  /** A member and the person recorded as their husband or wife (no account). */
  const couple = async () => {
    const tag = `P${++n}${'abcdefghijklmnopqrstuvwxyz'[n % 26]}`;
    const me = await f.member(`Me${tag} Test`, { birth: '1980-01-01' });
    const spouse = await f.person(`Partner${tag} Test`, { gender: 'FEMALE', birth: '1982-01-01' });
    await f.spouses(me.personId, spouse);
    return { me, spouse, tag };
  };
  const submit = (who: Member, target: string, changes: Record<string, unknown>) => cr.submitRequest(who.userId, {
    type: ChangeRequestType.ADD_CHILD, targetPersonId: target, proposedChanges: changes, reason: 'Fictional family record',
  });
  const newChild = (name: string, secondParentPersonId?: string) => ({
    primaryNameEnglish: name, gender: 'MALE', livingStatus: 'LIVING', birthDateAd: '2010-01-01',
    ...(secondParentPersonId ? { secondParentPersonId } : {}),
  });
  const admin = async (role: Role = Role.SUPER_ADMIN, branch: string = f.branchId) => {
    const id = await f.account(null, role);
    return { id, roles: [role], roleAssignments: [{ role, branchId: branch }] } as never;
  };
  const decide = async (id: string, status: ChangeRequestStatus.APPROVED | ChangeRequestStatus.REJECTED = ChangeRequestStatus.APPROVED) =>
    cr.reviewRequest(id, await admin(), { status, reviewNotes: 'Fictional review' });
  const links = () => (cr as unknown as { linkService: { canSeePerson: (...a: unknown[]) => Promise<boolean> } }).linkService;
  const parentsOf = async (childId: string) => (await f.db.query(
    'SELECT parent_id FROM parent_links WHERE child_id = $1', [childId])).rows.map((r) => r.parent_id).sort();
  const childrenNamed = async (name: string) => (await f.db.query(
    'SELECT p.id FROM persons p JOIN person_names n ON n.person_id = p.id WHERE n.full_name = $1', [name])).rows.map((r) => r.id);
  const status = async (id: string) =>
    (await f.db.query('SELECT status FROM genealogy_change_requests WHERE id = $1', [id])).rows[0].status;

  it('a corrected request sent again holds the tree before the request, as reviewing does', async () => {
    const { me, spouse, tag } = await couple();
    const request = await submit(me, me.personId, newChild(`Again${tag} Test`, spouse));
    await cr.requestCorrection(request.id, await admin(), 'Fictional: please check the date');
    // What a review of the same request does: the tree, then the request's row.
    await expect(duringTreeChange(f.db, 'SELECT 1 FROM genealogy_change_requests WHERE id=$1 FOR UPDATE', [request.id],
      () => cr.resubmit(request.id, me.userId, { proposedChanges: newChild(`Again${tag} Test`, spouse) } as never)))
      .resolves.toMatchObject({ status: 'PENDING' });
  });

  it('adds both links on approval, and one link for an app without the field', async () => {
    const { me, spouse, tag } = await couple();
    const both = await submit(me, me.personId, newChild(`Both${tag} Test`, spouse));
    await decide(both.id);
    const [a] = await childrenNamed(`Both${tag} Test`);
    expect(await parentsOf(a)).toEqual([me.personId, spouse].sort());

    const old = await submit(me, me.personId, newChild(`Old${tag} Test`));
    expect(old.proposedChanges).not.toHaveProperty('secondParentPersonId');
    await decide(old.id);
    const [b] = await childrenNamed(`Old${tag} Test`);
    expect(await parentsOf(b)).toEqual([me.personId]);
  });

  it('shows the admin both parents, and keeps the request when the other name is hidden from that admin', async () => {
    const { me, spouse, tag } = await couple();
    const request = await submit(me, me.personId, newChild(`Shown${tag} Test`, spouse));
    const plain = await submit(me, me.personId, newChild(`Plain${tag} Test`));
    const reviewer = await admin();
    const family = (await f.db.query('SELECT family_id FROM persons WHERE id = $1', [me.personId])).rows[0].family_id;
    const id = (reviewer as { id: string }).id;
    const list = async () => (await queue.toDecide({
      ...(reviewer as object), id,
      roleAssignments: [{ role: Role.BRANCH_ADMIN, branchId: f.branchId, familyId: family }],
    } as never, family)) as Array<Record<string, unknown>>;
    const shown = await list();
    expect(shown.find((i) => i.id === request.id)).toMatchObject({ secondParentName: { en: `Partner${tag} Test` } });
    expect(shown.find((i) => i.id === plain.id)).not.toHaveProperty('secondParentName');

    const spy = jest.spyOn(fam, 'canSee').mockResolvedValue(false);
    try {
      expect((await list()).find((i) => i.id === request.id)).toMatchObject({ secondParentName: {} });
    } finally { spy.mockRestore(); }
  });

  it('takes an existing child chosen from the tree, also one already linked to the other parent; never a third parent', async () => {
    const { me, spouse, tag } = await couple();
    // Who may be chosen from the tree is the ordinary rule, tried elsewhere: here the child is one the sender sees.
    const seen = jest.spyOn(links(), 'canSeePerson').mockResolvedValue(true);
    const free = await f.person(`Free${tag} Test`, { birth: '2010-01-01' });
    await decide((await submit(me, me.personId, { ...newChild(`Free${tag} Test`, spouse), childPersonId: free })).id);
    expect(await parentsOf(free)).toEqual([me.personId, spouse].sort());

    const half = await f.person(`Half${tag} Test`, { birth: '2011-01-01' });
    await f.parent(spouse, half);
    await decide((await submit(me, me.personId, { ...newChild(`Half${tag} Test`, spouse), childPersonId: half })).id);
    expect(await parentsOf(half)).toEqual([me.personId, spouse].sort());

    const taken = await f.person(`Taken${tag} Test`, { birth: '2012-01-01' });
    await f.parent(await f.person(`Elsewhere${tag} Test`), taken);
    await expect(submit(me, me.personId, { ...newChild(`Taken${tag} Test`, spouse), childPersonId: taken }))
      .rejects.toMatchObject({ response: { errorCode: 'CHILD_HAS_TWO_PARENTS' } });
    seen.mockRestore();
  });

  it('refuses when the marriage link was removed meanwhile; the admin can still return or decline it', async () => {
    const { me, spouse, tag } = await couple();
    const first = await submit(me, me.personId, newChild(`Gone${tag} Test`, spouse));
    const second = await submit(me, me.personId, newChild(`Gone2${tag} Test`, spouse));
    await f.db.query('DELETE FROM spouse_links WHERE person_id = $1', [me.personId]);
    await expect(decide(first.id)).rejects.toMatchObject({ response: { errorCode: 'SECOND_PARENT_UNAVAILABLE' } });
    expect(await childrenNamed(`Gone${tag} Test`)).toEqual([]);
    expect(await status(first.id)).toBe('PENDING');
    await cr.requestCorrection(first.id, await admin(), 'Please check who the parents are');
    expect(await status(first.id)).toBe('CORRECTION_REQUESTED');
    await decide(second.id, ChangeRequestStatus.REJECTED);
    expect(await status(second.id)).toBe('REJECTED');
  });

  it('adds nothing when the other parent was archived or the first parent merged or archived meanwhile', async () => {
    const one = await couple();
    const request = await submit(one.me, one.me.personId, newChild(`Arch${one.tag} Test`, one.spouse));
    await f.db.query('UPDATE persons SET is_archived = TRUE WHERE id = $1', [one.spouse]);
    await expect(decide(request.id)).rejects.toMatchObject({ response: { errorCode: 'SECOND_PARENT_UNAVAILABLE' } });
    expect(await childrenNamed(`Arch${one.tag} Test`)).toEqual([]);

    const two = await couple();
    const first = await submit(two.me, two.spouse, newChild(`FirstArch${two.tag} Test`, two.me.personId));
    await f.db.query('UPDATE persons SET is_archived = TRUE, version = version + 1 WHERE id = $1', [two.spouse]);
    await expect(decide(first.id)).rejects.toThrow();
    expect(await childrenNamed(`FirstArch${two.tag} Test`)).toEqual([]);

    const three = await couple();
    const merged = await submit(three.me, three.spouse, newChild(`Merged${three.tag} Test`, three.me.personId));
    const survivor = await f.person(`Partner${three.tag} Survivor`, { gender: 'FEMALE', birth: '1982-01-01' });
    const version = async (id: string) => (await f.db.query('SELECT version FROM persons WHERE id = $1', [id])).rows[0].version;
    await f.moduleRef.get(DuplicateService, { strict: false }).mergePersons({
      survivingPersonId: survivor, mergedPersonId: three.spouse, justificationReason: 'Fictional duplicate',
      survivingPersonVersion: await version(survivor), mergedPersonVersion: await version(three.spouse),
    }, await admin());
    // The record it was asked on is another one now: answered as any changed record, and nothing is half made.
    await expect(decide(merged.id)).rejects.toMatchObject({ response: { errorCode: ErrorCode.STALE_UPDATE_DETECTED } });
    expect(await childrenNamed(`Merged${three.tag} Test`)).toEqual([]);
  });

  it('does not let the other parent of a child be named by a sender who cannot see them', async () => {
    const { me, spouse, tag } = await couple();
    const spy = jest.spyOn(links(), 'canSeePerson')
      .mockImplementation(async (...args: unknown[]) => args[2] !== spouse);
    try {
      await expect(submit(me, me.personId, newChild(`Unseen${tag} Test`, spouse)))
        .rejects.toMatchObject({ response: { errorCode: ErrorCode.PERSON_NOT_FOUND } });
    } finally { spy.mockRestore(); }
  });

  it('does not count a close relative of the other parent as somebody who can decide', async () => {
    const { me, spouse, tag } = await couple();
    const inLaw = await f.account(null, Role.BRANCH_ADMIN);
    const inLawPerson = await f.person(`Inlaw${tag} Test`, { birth: '1955-01-01' });
    await f.link(inLaw, inLawPerson);
    await f.parent(inLawPerson, spouse);
    const plain = await submit(me, me.personId, newChild(`NoSecond${tag} Test`));
    const request = await submit(me, me.personId, newChild(`WithSecond${tag} Test`, spouse));
    await f.db.query('UPDATE genealogy_change_requests SET relative_state = NULL WHERE id = ANY($1::uuid[])', [[plain.id, request.id]]);
    expect(await additionReviewers(f.db as never, plain.id)).toContain(inLaw);
    expect(await additionReviewers(f.db as never, request.id)).not.toContain(inLaw);
  });

  it('takes the same child asked under the other parent as already waiting', async () => {
    const { me, spouse, tag } = await couple();
    await submit(me, me.personId, newChild(`Twice${tag} Test`, spouse));
    await expect(submit(me, spouse, newChild(`Twice${tag} Test`, me.personId)))
      .rejects.toMatchObject({ response: { errorCode: 'ADDITION_ALREADY_WAITING' } });
    await expect(submit(me, spouse, newChild(`Twice${tag} Test`)))
      .rejects.toMatchObject({ response: { errorCode: 'ADDITION_ALREADY_WAITING' } });
  });

  it('holds the other parent to the same age rule where no admin looks', async () => {
    const { me, spouse, tag } = await couple();
    await f.db.query("UPDATE persons SET birth_date_ad = '2000-01-01' WHERE id = $1", [spouse]);
    const proposal = (second?: string) => ({
      id: randomUUID(), type: 'ADD_CHILD', requesterUserId: me.userId, targetPersonId: me.personId,
      changes: newChild(`Young${tag} Test`, second),
    });
    await f.db.transaction(async (client) => {
      expect(await fam.allowedInTree(client, proposal())).toBe(true);
      expect(await fam.allowedInTree(client, proposal(spouse))).toBe(false);
    });
  });

  it('carries the choice through "add my close family", and the spouse’s own waiting request stays current', async () => {
    const { me, spouse, tag } = await couple();
    const waiting = await cr.submitRequest(me.userId, {
      type: ChangeRequestType.ADD_PARENT, targetPersonId: spouse, reason: 'Fictional family record',
      proposedChanges: { primaryNameEnglish: `Grand${tag} Test`, gender: 'MALE', livingStatus: 'DECEASED' },
    });
    await f.db.query("UPDATE genealogy_change_requests SET relative_state = 'OPEN', relative_expires_at = NOW() + INTERVAL '1 day' WHERE id = $1", [waiting.id]);
    const sent = await f.moduleRef.get(FamilySendingService, { strict: false }).send(me.userId, {
      sendingId: randomUUID(),
      people: [{ key: 'c1', relation: 'CHILD', primaryNameEnglish: `Sent${tag} Test`, livingStatus: 'LIVING', secondParentPersonId: spouse }],
    });
    await decide(sent.people[0].requestId!);
    const [child] = await childrenNamed(`Sent${tag} Test`);
    expect(await parentsOf(child)).toEqual([me.personId, spouse].sort());
    const row = (await f.db.query(
      'SELECT r.base_version, p.version FROM genealogy_change_requests r JOIN persons p ON p.id = r.target_person_id WHERE r.id = $1',
      [waiting.id])).rows[0];
    expect(row.base_version).toBe(row.version);
  });

  it('does not let a branch admin link a parent of another branch', async () => {
    const { me, spouse, tag } = await couple();
    const other = (await f.db.query(
      'INSERT INTO branches (code, name_nepali, name_english) VALUES ($1, $2, $2) RETURNING id',
      [`B-P92-${randomUUID().slice(0, 8)}`, 'Fictional Other'])).rows[0].id;
    await f.db.query('UPDATE persons SET branch_id = $2 WHERE id = $1', [spouse, other]);
    const request = await submit(me, me.personId, newChild(`Cross${tag} Test`, spouse));
    await expect(cr.reviewRequest(request.id, await admin(Role.BRANCH_ADMIN), { status: ChangeRequestStatus.APPROVED, reviewNotes: 'Fictional review' }))
      .rejects.toMatchObject({ response: { errorCode: ErrorCode.BRANCH_MISMATCH } });
    expect(await childrenNamed(`Cross${tag} Test`)).toEqual([]);
  });

  it('takes both links back when what one admin decided alone is undone', async () => {
    const { me, spouse, tag } = await couple();
    const request = await submit(me, me.personId, newChild(`Undo${tag} Test`, spouse));
    await decide(request.id);
    const [child] = await childrenNamed(`Undo${tag} Test`);
    expect(await parentsOf(child)).toHaveLength(2);
    // The one step of that undo which touches the tree (alone-decisions.service.ts).
    const undo = f.moduleRef.get(AloneDecisionsService, { strict: false }) as unknown as
      { removeMadeRecords(client: unknown, ids: string[], actor: string): Promise<void> };
    await f.db.transaction((client) => undo.removeMadeRecords(client, [child], me.userId));
    expect(await parentsOf(child)).toEqual([]);
  });
});
