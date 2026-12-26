import { randomUUID } from 'crypto';
import { RelativeInvitationIssuedDto, Role } from '@kashyap/contracts';
import { FIRST_FAMILY_ID } from '../src/database/repositories/families';
import { UserRepository } from '../src/database/repositories/user.repository';
import { AccountDeletionService } from '../src/modules/profile/account-deletion.service';
import { Reader, twoFamilies, TwoFamilies } from './helpers/two-families';

/**
 * Whoever is joined to a person, or taken off it, enters or leaves that person's family in the same step. Shown with
 * the second family, so that nothing passes only because the first family is the default.
 */
describe('Memberships follow every join and every undone join', () => {
  let t: TwoFamilies;
  let verifier: Reader;
  const ok = (...args: Parameters<TwoFamilies['must']>) => t.must(...args);
  const memberships = async (who: { userId: string }) =>
    (await t.db.query('SELECT family_id AS family, person_id AS person, role, status FROM family_memberships WHERE account_id=$1 ORDER BY created_at', [who.userId])).rows;
  const joined = (person: string) => [{ family: t.B.family, person, role: 'MEMBER', status: 'ACTIVE' }];
  const left = () => [{ family: t.B.family, person: null, role: 'MEMBER', status: 'ENDED' }];
  const place = async (who: { userId: string }) => (await t.db.query('SELECT person_id FROM user_accounts WHERE id=$1', [who.userId])).rows[0].person_id as string | null;
  const familyOf = async (person: string) => (await t.db.query('SELECT family_id FROM persons WHERE id=$1', [person])).rows[0].family_id as string;
  let made = 0;
  const relative = async (living = 'LIVING') => {
    const name = `Bemextra${++made}`;
    const id = await t.id(`INSERT INTO persons(gender,living_status,branch_id,family_id,generation,birth_date_ad,profile_visibility,version)
      VALUES('FEMALE',$1,$2,$3,3,'1990-01-01','VERIFIED_COMMUNITY',1) RETURNING id`, [living, t.B.branch, t.B.family]);
    await t.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en',$2,'Madeup-Rai',$3,TRUE)", [id, name, `${name} Madeup-Rai`]);
    return { id, name };
  };
  const childOfOwner = async () => {
    const child = await relative();
    await t.db.query("INSERT INTO parent_links(parent_id,child_id,confidence,family_id) VALUES($1,$2,'VERIFIED',$3)", [t.B.owner.personId, child.id, t.B.family]);
    return child;
  };

  beforeAll(async () => {
    t = await twoFamilies('family_memberships');
    const userId = await t.f.account(null, Role.REGISTERED_USER);
    await t.db.query('INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,$2,$3)', [userId, Role.BRANCH_VERIFIER, t.B.branch]);
    verifier = { userId, personId: '', token: await t.f.token(userId) };
    // These journeys have the main admin answer for family B, who since the family walls must belong to it to see it.
    await t.db.query('INSERT INTO family_memberships(account_id,family_id) VALUES($1,$2)', [t.A.chief.userId, t.B.family]);
  }, 180000);
  afterAll(async () => { await t?.close(); });

  it('a claim that is approved, and a dispute that shows it was wrong', async () => {
    const target = await relative(), who = await t.B.newcomer(target.name);
    // A claim is only for a record the claimant may open.
    await t.db.query("UPDATE persons SET profile_visibility='PUBLIC' WHERE id=$1", [target.id]);
    const claim = await ok(who, 'post', '/claims', { targetPersonId: target.id, relationshipDescription: 'Fictional: this is me', statementOfTruth: true });
    await ok(verifier, 'post', `/claims/${claim.id}/tier1-review`, { decision: 'VOUCHED', notes: 'Fictional check' });
    expect(await memberships(who)).toEqual([]);
    await ok(t.A.chief, 'post', `/claims/${claim.id}/tier2-review`, { decision: 'APPROVED', notes: 'Fictional check' });
    expect(await place(who)).toBe(target.id);
    expect(await memberships(who)).toEqual(joined(target.id));
    const dispute = await ok(t.B.second, 'post', `/claims/${claim.id}/dispute`, { reason: 'Fictional: somebody else' });
    // Whoever approved the claim does not decide its dispute.
    const other = await t.f.account(null, Role.SUPER_ADMIN);
    await t.db.query('INSERT INTO family_memberships(account_id,family_id) VALUES($1,$2)', [other, t.B.family]);
    await ok({ userId: other, personId: '', token: await t.f.token(other) }, 'post', `/claims/disputes/${dispute.id}/resolve`, { decision: 'RESOLVED', notes: 'Fictional: wrong person' });
    expect(await place(who)).toBeNull();
    expect(await memberships(who)).toEqual(left());
  });

  it('an invitation to a relative, its undoing, and the same account joining again', async () => {
    const child = await childOfOwner(), who = await t.B.newcomer(child.name);
    const join = async () => {
      const issued = await ok(t.B.owner, 'post', '/relative-invitations', { personId: child.id }) as RelativeInvitationIssuedDto;
      await ok(who, 'post', '/relative-invitations/answer', { token: issued.link.split('#')[1], isMe: true });
      expect((await memberships(who)).filter((m) => m.status === 'ACTIVE')).toEqual([]);
      await ok(t.B.owner, 'post', `/relative-invitations/${issued.id}/confirm`, { isThem: true });
      expect(await memberships(who)).toEqual(joined(child.id));
      return issued.id;
    };
    const first = await join();
    await ok(t.A.chief, 'post', `/admin/relative-invitations/${first}/undo`, { reason: 'Fictional: wrong person' });
    expect(await place(who)).toBeNull();
    expect(await memberships(who)).toEqual(left());
    await join();
  });

  it('is one step with the join: when the membership cannot be written, nobody is joined', async () => {
    const child = await childOfOwner(), who = await t.B.newcomer(child.name);
    const issued = await ok(t.B.owner, 'post', '/relative-invitations', { personId: child.id }) as RelativeInvitationIssuedDto;
    await ok(who, 'post', '/relative-invitations/answer', { token: issued.link.split('#')[1], isMe: true });
    await t.db.query("ALTER TABLE family_memberships ADD CONSTRAINT made_up_stop CHECK (role = 'NOBODY') NOT VALID");
    try {
      expect((await t.call(t.B.owner, 'post', `/relative-invitations/${issued.id}/confirm`, { isThem: true })).status).toBe(500);
    } finally {
      await t.db.query('ALTER TABLE family_memberships DROP CONSTRAINT made_up_stop');
    }
    expect(await place(who)).toBeNull();
    expect(await memberships(who)).toEqual([]);
  });

  it('an invitation to one exact record', async () => {
    const target = await relative(), who = await t.B.newcomer(target.name);
    const email = `${target.name.toLowerCase()}@example.test`;
    await t.db.query('INSERT INTO account_email_identities(email,user_id) VALUES($1,$2)', [email, who.userId]);
    const issued = await ok(verifier, 'post', '/person-invitations', { creationKey: randomUUID(), personId: target.id, recipient: { channel: 'EMAIL', value: email }, reason: 'Fictional exact-record review' });
    await ok(who, 'post', '/person-invitations/redeem', { token: issued.token });
    expect(await memberships(who)).toEqual(joined(target.id));
  });

  it('a yes between a member and a newcomer makes the new person in the member’s family, and a review that undoes it', async () => {
    const who = await t.B.newcomer('Bemspouse');
    const { id } = await ok(who, 'post', '/genealogy/link-requests', { targetPersonId: t.B.second.personId, relation: 'SPOUSE_OF_ME' });
    await ok(who, 'post', `/genealogy/link-requests/${id}/accept`);
    await ok(t.B.second, 'post', `/genealogy/link-requests/${id}/accept`);
    const person = (await place(who))!;
    expect(await familyOf(person)).toBe(t.B.family);
    expect(await memberships(who)).toEqual(joined(person));
    const sample = await t.id('SELECT id FROM link_samples WHERE link_request_id=$1', [id]);
    // After a merge the marriage and the account are on another record, so an undo here would only say it worked.
    await t.db.query("UPDATE persons SET is_archived=TRUE, archive_reason='MERGED_INTO:' || $2::text WHERE id=$1", [t.B.second.personId, t.B.owner.personId]);
    const refused = await t.call(t.A.chief, 'post', `/admin/link-samples/${sample}/decision`, { decision: 'revert', reason: 'Fictional mistake' });
    expect([refused.status, refused.body.errorCode]).toEqual([409, 'LINK_PERSON_MERGED']);
    await t.db.query('UPDATE persons SET is_archived=FALSE, archive_reason=NULL WHERE id=$1', [t.B.second.personId]);
    await ok(t.A.chief, 'post', `/admin/link-samples/${sample}/decision`, { decision: 'revert', reason: 'Fictional mistake' });
    expect(await place(who)).toBeNull();
    expect(await memberships(who)).toEqual(left());
  });

  it('a newcomer whom an admin adds as a new person, or joins to a record, and a join moved to a new account', async () => {
    const child = await t.B.newcomer('Bemadded');
    const asked = await ok(child, 'post', '/newcomers/ask', { fatherName: 'Bemowner' });
    await ok(t.A.chief, 'post', `/newcomers/${asked.id}/add`, { relativePersonId: t.B.owner.personId, relation: 'CHILD' });
    const added = (await place(child))!;
    expect(await familyOf(added)).toBe(t.B.family);
    expect(await memberships(child)).toEqual(joined(added));

    const record = await relative(), old = await t.B.newcomer(record.name), fresh = await t.B.newcomer(record.name);
    const first = await ok(old, 'post', '/newcomers/ask', { fatherName: 'Bemowner' });
    await ok(t.A.chief, 'post', `/newcomers/${first.id}/add`, { connectPersonId: record.id });
    expect(await memberships(old)).toEqual(joined(record.id));
    const again = await ok(fresh, 'post', '/newcomers/ask', { fatherName: 'Bemowner', usedBefore: true });
    await ok(t.A.chief, 'post', `/newcomers/${again.id}/move-join`, { personId: record.id, reason: 'Spoke by phone, same person' });
    expect(await memberships(old)).toEqual(left());
    expect(await memberships(fresh)).toEqual(joined(record.id));
  });

  it('a merge takes the account and its membership to the record that stays', async () => {
    const stays = await relative(), goes = await relative(), who = await t.B.newcomer(goes.name);
    const asked = await ok(who, 'post', '/newcomers/ask', { fatherName: 'Bemowner' });
    await ok(t.A.chief, 'post', `/newcomers/${asked.id}/add`, { connectPersonId: goes.id });
    const version = async (id: string) => (await t.db.query('SELECT version FROM persons WHERE id=$1', [id])).rows[0].version;
    await t.db.query(
      `INSERT INTO duplicate_candidates (person_a_id, person_b_id, confidence_score, detection_signals)
       VALUES (LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid), 0.9, '{}') ON CONFLICT DO NOTHING`, [stays.id, goes.id]);
    await ok(t.A.chief, 'post', '/genealogy/duplicates/merge', { survivingPersonId: stays.id, mergedPersonId: goes.id, justificationReason: 'Fictional: one person twice',
      survivingPersonVersion: await version(stays.id), mergedPersonVersion: await version(goes.id) });
    expect(await place(who)).toBe(stays.id);
    expect(await memberships(who)).toEqual(joined(stays.id));
  });

  it('records of two families are never merged, and a branch admin of one learns nothing about the other', async () => {
    const body = { survivingPersonId: t.A.father, mergedPersonId: t.B.people.Bemuncle, justificationReason: 'Fictional', survivingPersonVersion: 1, mergedPersonVersion: 1 };
    for (const b of [body, { ...body, survivingPersonId: body.mergedPersonId, mergedPersonId: body.survivingPersonId }]) {
      const res = await t.call(t.A.chief, 'post', '/genealogy/duplicates/merge', b);
      expect([res.status, res.body.errorCode, res.body.message]).toEqual([409, 'CANNOT_MERGE_DIFFERENT_FAMILIES',
        'These two records belong to different families, so they cannot be merged. Each family keeps its own record.']);
    }
    // The record of family A does not exist for them.
    expect((await t.call(t.B.owner, 'post', '/genealogy/duplicates/merge', body)).status).toBe(404);
    expect((await t.db.query('SELECT 1 FROM persons WHERE id=ANY($1) AND is_archived', [[t.A.father, t.B.people.Bemuncle]])).rows).toEqual([]);
  });

  it('a person written by an admin lands in the family of the branch', async () => {
    const res = await ok(t.B.owner, 'post', '/genealogy/people', { names: [{ language: 'en', firstName: 'Bemwritten', lastName: 'Madeup-Rai', fullName: 'Bemwritten Madeup-Rai', isPrimary: true }],
      gender: 'FEMALE', livingStatus: 'LIVING', branchId: t.B.branch, generation: 3, justificationReason: 'Written down from a fictional family book' });
    expect(await familyOf(res.id)).toBe(t.B.family);
  });

  it('a deleted account keeps no membership', async () => {
    const child = await childOfOwner(), who = await t.B.newcomer(child.name);
    const issued = await ok(t.B.owner, 'post', '/relative-invitations', { personId: child.id }) as RelativeInvitationIssuedDto;
    await ok(who, 'post', '/relative-invitations/answer', { token: issued.link.split('#')[1], isMe: true });
    await ok(t.B.owner, 'post', `/relative-invitations/${issued.id}/confirm`, { isThem: true });
    expect(await memberships(who)).toEqual(joined(child.id));
    await t.db.query("UPDATE user_accounts SET deletion_requested_at=NOW()-INTERVAL '31 days', deletion_effective_at=NOW()-INTERVAL '1 day' WHERE id=$1", [who.userId]);
    expect((await t.f.moduleRef.get(AccountDeletionService).runDue(new Date())).completed).toBe(1);
    expect(await memberships(who)).toEqual([]);
    expect(await familyOf(child.id)).toBe(t.B.family);
  });

  it('the main admin roles of today show in the first family only', async () => {
    const users = t.f.moduleRef.get(UserRepository);
    const roleIn = async (who: Reader) => (await memberships(who)).map((m) => [m.family, m.role]);
    await t.db.query('DELETE FROM family_memberships WHERE account_id=$1 AND family_id=$2', [t.A.chief.userId, t.B.family]);
    expect(await roleIn(t.A.chief)).toEqual([[FIRST_FAMILY_ID, 'OWNER']]);
    await users.assignRole(t.A.bina.userId, Role.CENTRAL_ADMIN, null);
    expect(await roleIn(t.A.bina)).toEqual([[FIRST_FAMILY_ID, 'ADMIN']]);
    await users.assignRole(t.A.bina.userId, Role.SUPER_ADMIN, null);
    expect(await roleIn(t.A.bina)).toEqual([[FIRST_FAMILY_ID, 'OWNER']]);
    await users.revokeRole(t.A.bina.userId, Role.SUPER_ADMIN, null);
    expect(await roleIn(t.A.bina)).toEqual([[FIRST_FAMILY_ID, 'ADMIN']]);
    await users.revokeRole(t.A.bina.userId, Role.CENTRAL_ADMIN, null);
    expect(await roleIn(t.A.bina)).toEqual([[FIRST_FAMILY_ID, 'MEMBER']]);
    await users.assignRole(t.B.second.userId, Role.CENTRAL_ADMIN, null);
    expect(await roleIn(t.B.second)).toEqual([[t.B.family, 'MEMBER']]);
    await users.revokeRole(t.B.second.userId, Role.CENTRAL_ADMIN, null);
    expect(await roleIn(t.B.owner)).toEqual([[t.B.family, 'OWNER']]);
  });
});
