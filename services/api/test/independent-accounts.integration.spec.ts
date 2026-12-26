import { ChangeRequestStatus, ChangeRequestType, Role } from '@kashyap/contracts';
import { randomBytes } from 'crypto';
import { notIndependentSql } from '../src/database/repositories/brought-in';
import { ChangeRequestsService } from '../src/modules/change-requests/change-requests.service';
import { FamilyAddService } from '../src/modules/change-requests/family-add.service';
import { QrJoinedService } from '../src/modules/claims/qr-joined.service';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';

// Whose word is their own, when one person may hold several accounts. Fictional people only.
describe('Accounts that are not independent of each other (PostgreSQL)', () => {
  let f: FamilyFixture;
  let cr: ChangeRequestsService;
  let fam: FamilyAddService;

  beforeAll(async () => {
    process.env.RELATIVE_INVITES_ENABLED = 'true';
    f = await familyFixture('independent_accounts');
    cr = f.moduleRef.get(ChangeRequestsService);
    fam = f.moduleRef.get(FamilyAddService, { strict: false });
  }, 120000);
  afterAll(async () => { delete process.env.RELATIVE_INVITES_ENABLED; if (f) await f.close(); });

  let n = 0;
  /** Brothers and sisters, all members: each is close enough to confirm for any other. */
  const siblings = async <K extends string>(...keys: K[]): Promise<Record<K, Member>> => {
    const tag = `Q${++n}`;
    const root = await f.person(`Root${tag} Test`, { birth: '1940-01-01' });
    const made = {} as Record<K, Member>;
    for (const key of keys) {
      made[key] = await f.member(`${key}${tag} Test`, { birth: '1980-01-01' });
      await f.parent(root, made[key].personId);
    }
    return made;
  };
  const claimOf = async (who: Member) => (await f.db.query(
    `INSERT INTO profile_claims (target_person_id, claimant_user_id, status, via, relationship_description, statement_of_truth, reviewed_at)
     VALUES ($1, $2, 'APPROVED', 'invitation', 'Fictional', TRUE, now()) RETURNING id`, [who.personId, who.userId])).rows[0].id as string;
  /** The record a relative's invitation leaves. */
  const invited = async (by: Member, who: Member) => (await f.db.query(
    `INSERT INTO relative_invitations (target_person_id, inviter_user_id, inviter_person_id, relation, token_hash, status, expires_at,
       opened_by, opened_at, decided_by, decided_at, claim_id)
     VALUES ($1, $2, $3, 'SIBLING', md5(random()::text) || md5(random()::text), 'JOINED', now() + interval '1 day', $4, now(), $2, now(), $5) RETURNING id`,
    [who.personId, by.userId, by.personId, who.userId, await claimOf(who)])).rows[0].id as string;
  /** The record a QR code leaves, long enough ago that the first week is over. */
  const scanned = async (by: Member, who: Member) => (await f.db.query(
    `INSERT INTO qr_join_codes (target_person_id, inviter_user_id, inviter_person_id, inviter_session_id, token_hash, status,
       created_at, expires_at, matched_at, used_by, used_at, claim_id)
     VALUES ($1, $2, $3, gen_random_uuid(), md5(random()::text) || md5(random()::text), 'USED',
       now() - interval '400 days', now() - interval '399 days', now() - interval '400 days', $4, now() - interval '400 days', $5) RETURNING id`,
    [who.personId, by.userId, by.personId, who.userId, await claimOf(who)])).rows[0].id as string;
  const vouch = (codeId: string, by: Member) => f.db.query('UPDATE qr_join_codes SET vouched_by = $2, vouched_at = now() WHERE id = $1', [codeId, by.userId]);

  /** The same answer whichever way round it is asked. */
  const dependent = async (a: Member, b: Member): Promise<boolean> => {
    const [one, other] = await Promise.all([[a, b], [b, a]].map(async ([x, y]) =>
      (await f.db.query(`SELECT ${notIndependentSql('$1::uuid', '$2::uuid')} AS yes`, [x.userId, y.userId])).rows[0].yes as boolean));
    expect(one).toBe(other);
    return one;
  };
  const addChild = (who: Member) => cr.submitRequest(who.userId, {
    type: ChangeRequestType.ADD_CHILD, targetPersonId: who.personId, reason: 'Fictional family record',
    proposedChanges: { primaryNameEnglish: `${Array.from(randomBytes(12), (b) => String.fromCharCode(97 + (b % 26))).join('')} Test`, gender: 'MALE', birthYearBs: 2072 },
  });
  const notFound = { status: 404, response: { errorCode: 'CHANGE_REQUEST_NOT_FOUND' } };
  const cannotConfirm = async (viewer: Member, request: { id: string }) => {
    expect((await fam.toConfirm(viewer.userId)).map((item) => item.id)).not.toContain(request.id);
    await expect(fam.confirm(request.id, viewer.userId)).rejects.toMatchObject(notFound);
  };

  it('A brings in B and B brings in C: A and C never confirm for each other', async () => {
    const { a, b, c, d } = await siblings('a', 'b', 'c', 'd');
    await invited(a, b);
    await invited(b, c);
    expect(await dependent(a, c)).toBe(true);
    const request = await addChild(c);
    await cannotConfirm(a, request);
    await cannotConfirm(b, request);
    await expect(fam.confirm(request.id, d.userId)).resolves.toEqual({ status: 'CONFIRMED' });
  });

  it('follows a longer line, by invitation and QR code mixed', async () => {
    const { a, b, c, d } = await siblings('a', 'b', 'c', 'd');
    await invited(a, b);
    await scanned(b, c);
    await invited(c, d);
    for (const [x, y] of [[a, c], [a, d], [b, d]]) expect(await dependent(x, y)).toBe(true);
    await cannotConfirm(a, await addChild(d));
  });

  it('two accounts A brought in by QR code, or one by QR code and one by invitation, are not independent', async () => {
    const { a, b, c, d, e } = await siblings('a', 'b', 'c', 'd', 'e');
    await scanned(a, b);
    await scanned(a, c);
    await invited(a, d);
    for (const [x, y] of [[b, c], [b, d], [c, d]]) expect(await dependent(x, y)).toBe(true);
    const request = await addChild(b);
    await cannotConfirm(c, request);
    await cannotConfirm(d, request);
    await expect(fam.confirm(request.id, e.userId)).resolves.toEqual({ status: 'CONFIRMED' });
    // Cousins further down the two lines are tied as well.
    const { x, y } = await siblings('x', 'y');
    await invited(b, x);
    await invited(c, y);
    expect(await dependent(x, y)).toBe(true);
  });

  it('brothers and sisters invited by the same relative still confirm each other (no record to tell them apart)', async () => {
    const { a, b, c, x, y } = await siblings('a', 'b', 'c', 'x', 'y');
    await invited(a, b);
    await invited(a, c);
    await invited(b, x);
    await invited(c, y);
    expect(await dependent(b, c)).toBe(false);
    expect(await dependent(x, y)).toBe(false);
    await expect(fam.confirm((await addChild(b)).id, c.userId)).resolves.toEqual({ status: 'CONFIRMED' });
    // Also when the one who invited them had themselves come in by a QR code: that join is above the meeting.
    const { top } = await siblings('top');
    await scanned(top, a);
    expect(await dependent(b, c)).toBe(false);
    expect(await dependent(top, b)).toBe(true);
  });

  it('a second relative\'s word ends the line at that account, but never the one step', async () => {
    const { a, b, c, d, e } = await siblings('a', 'b', 'c', 'd', 'e');
    const ab = await scanned(a, b);
    await invited(b, c);
    const ad = await scanned(a, d);
    expect(await dependent(a, c)).toBe(true);
    expect(await dependent(b, d)).toBe(true);
    await vouch(ab, e);
    expect(await dependent(a, c)).toBe(false);
    expect(await dependent(c, d)).toBe(false);
    expect(await dependent(b, d)).toBe(false);
    expect(await dependent(a, b)).toBe(true);
    expect(await dependent(b, c)).toBe(true);
    await vouch(ad, e);
    expect(await dependent(a, d)).toBe(true);
  });

  it('ends on a loop, and leaves outsiders and separate lines alone', async () => {
    const { a, b, c, x, y } = await siblings('a', 'b', 'c', 'x', 'y');
    await invited(a, b);
    await invited(b, c);
    await invited(c, a);
    expect(await dependent(a, c)).toBe(true);
    await invited(x, y);
    expect(await dependent(a, x)).toBe(false);
    expect(await dependent(c, y)).toBe(false);
    await expect(fam.confirm((await addChild(a)).id, y.userId)).resolves.toEqual({ status: 'CONFIRMED' });
  });

  it('a join that was undone no longer counts', async () => {
    const { a, b, c } = await siblings('a', 'b', 'c');
    await invited(a, b);
    const second = await invited(b, c);
    expect(await dependent(a, c)).toBe(true);
    await f.db.query("UPDATE relative_invitations SET status = 'UNDONE', undone_at = now() WHERE id = $1", [second]);
    expect(await dependent(a, c)).toBe(false);
  });

  it('follows the inviter\'s place to their new account, also higher up the line', async () => {
    const { a, b, c } = await siblings('a', 'b', 'c');
    await invited(a, b);
    await invited(b, c);
    const moved = { userId: await f.account(), personId: a.personId };
    await f.db.query('UPDATE user_accounts SET person_id = NULL WHERE id = $1', [a.userId]);
    await f.link(moved.userId, a.personId);
    expect(await dependent(moved, c)).toBe(true);
    expect(await dependent(a, c)).toBe(true);
  });

  it('when nobody near is independent, an administrator can still approve', async () => {
    const { a, b, c } = await siblings('a', 'b', 'c');
    await invited(a, b);
    await invited(b, c);
    await f.db.query('DELETE FROM parent_links WHERE child_id = $1', [b.personId]);
    const request = await addChild(c);
    expect(request.confirmation).toBe('ADMIN');
    const admin = await f.account(null, Role.REGISTERED_USER);
    await f.db.query("INSERT INTO user_roles (user_id, role) VALUES ($1, 'SUPER_ADMIN')", [admin]);
    await expect(cr.reviewRequest(request.id, { id: admin, roles: [Role.SUPER_ADMIN], roleAssignments: [{ role: Role.SUPER_ADMIN, branchId: null }], branchIds: [] } as never,
      { status: ChangeRequestStatus.APPROVED, reviewNotes: 'Fictional' } as never)).resolves.toBeTruthy();
  });

  it('"I know this person" is refused to anybody higher up the line', async () => {
    const after = f.moduleRef.get(QrJoinedService, { strict: false });
    const other = { status: 409, response: { errorCode: 'QR_JOIN_OTHER_RELATIVE' } };
    const confirm = (who: Member, code: string) => after.confirm({ id: who.userId, roles: [Role.VERIFIED_MEMBER], roleAssignments: [{ role: Role.VERIFIED_MEMBER, branchId: f.branchId }], branchIds: [f.branchId] } as never, code);
    const { a, b, c, d, e, g } = await siblings('a', 'b', 'c', 'd', 'e', 'g');
    await invited(a, b);
    const bc = await scanned(b, c);
    await expect(confirm(a, bc)).rejects.toMatchObject(other);
    const cd = await scanned(c, d);
    await expect(confirm(a, cd)).rejects.toMatchObject(other);
    await expect(confirm(b, cd)).rejects.toMatchObject(other);
    // Having once shown a code of one's own does not take away a say about an unrelated join.
    await scanned(e, g);
    await expect(confirm(e, cd)).resolves.toEqual({ confirmed: true });
  });
});
