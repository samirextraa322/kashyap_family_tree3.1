import { startMembership, syncFamilyAdminRoles } from '../src/database/repositories/families';
import { FamilyConnectionsService } from '../src/modules/families/connections.service';
import { branchFamily, BranchFamily, Who } from './helpers/branch-family';

/**
 * Item 3 of BRANCH-LAST-43:
 * The newcomer waiting list and a pending family connection must not reveal the name
 * of somebody a private branch hides from the reader, using branch-wall.ts.
 */
describe('Private branches: newcomer waiting list and pending family connection', () => {
  const beforeConnect = process.env.FAMILIES_CONNECT_ENABLED;
  let t: BranchFamily;
  let dharan: string;
  let newcomerLink: { userId: string; token: string };
  let newcomerInvite: { userId: string; token: string };
  let otherOwner: Who;
  let connectionId: string;
  let closed = false;

  const close = async () => {
    if (!closed) {
      await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });
      closed = true;
    }
  };

  beforeAll(async () => {
    process.env.FAMILIES_CONNECT_ENABLED = 'true';
    t = await branchFamily('family_branches_waiting_connect');
    ({ dharan } = await t.branches());
    for (const name of ['Prvadmin', 'Prvtwo']) {
      await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p[name] });
    }

    // Newcomer 1: pending LINK request to Prvuncle (inside Dharan).
    const u1 = await t.f.account({
      personalProfile: { fullName: 'Nila Waiting', nameLanguage: 'en', birthDate: { calendar: 'AD', value: '2000-01-01' } },
    });
    await t.db.query('UPDATE user_accounts SET is_phone_verified = TRUE WHERE id = $1', [u1]);
    newcomerLink = { userId: u1, token: await t.f.token(u1) };
    await t.db.query(
      `INSERT INTO link_requests (parent_person_id, parent_account_id, child_account_id, proposer_account_id, proposer_relation, parent_role, status, expires_at, kind)
       VALUES ($1, $2, $3, $3, 'PARENT_OF_ME', 'BIOLOGICAL', 'proposed', NOW() + INTERVAL '7 days', 'parent_child')`,
      [t.p.Prvadmin, t.who.Prvadmin.userId, u1],
    );

    // Newcomer 2: pending RELATIVE_INVITATION from Prvadmin (inside Dharan).
    const u2 = await t.f.account({
      personalProfile: { fullName: 'Tara Invited', nameLanguage: 'en', birthDate: { calendar: 'AD', value: '2000-01-01' } },
    });
    await t.db.query('UPDATE user_accounts SET is_phone_verified = TRUE WHERE id = $1', [u2]);
    newcomerInvite = { userId: u2, token: await t.f.token(u2) };
    const inviteTarget = await t.person('Prvtarget', 'FEMALE', 'LIVING', '2000-01-01');
    await t.parent('Prvadmin', 'Prvtarget');
    await t.db.query(
      `INSERT INTO relative_invitations (target_person_id, inviter_user_id, inviter_person_id, relation, token_hash, status, expires_at, opened_by, opened_at)
       VALUES ($1, $2, $3, 'CHILD', repeat('b', 64), 'WAITING', NOW() + INTERVAL '7 days', $4, NOW())`,
      [inviteTarget, t.who.Prvadmin.userId, t.p.Prvadmin, u2],
    );

    // Pending family connection between a second family ("Other") and Dorvan's Prvadmin (inside Dharan).
    const otherFam = await t.id("INSERT INTO families (name_english) VALUES ('Other connected family') RETURNING id");
    const otherBranch = await t.id(
      "INSERT INTO branches (code, name_nepali, name_english, family_id) VALUES ('B-OTHER', 'अन्य', 'Other records', $1) RETURNING id",
      [otherFam],
    );
    const rupaId = await t.id(
      `INSERT INTO persons (gender, living_status, branch_id, family_id, generation, birth_date_ad, profile_visibility, version)
       VALUES ('FEMALE', 'LIVING', $1, $2, 3, '1982-01-01', 'VERIFIED_COMMUNITY', 1) RETURNING id`,
      [otherBranch, otherFam],
    );
    await t.db.query(
      "INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary) VALUES ($1, 'en', 'Rupa', 'Otherfam', 'Rupa Otherfam', TRUE)",
      [rupaId],
    );
    const prvMirrorInOther = await t.id(
      `INSERT INTO persons (gender, living_status, branch_id, family_id, generation, birth_date_ad, profile_visibility, version)
       VALUES ('MALE', 'LIVING', $1, $2, 3, '1980-01-01', 'VERIFIED_COMMUNITY', 1) RETURNING id`,
      [otherBranch, otherFam],
    );
    await t.db.query(
      "INSERT INTO person_names (person_id, language, first_name, last_name, full_name, is_primary) VALUES ($1, 'en', 'Mirror', 'Otherfam', 'Mirror Otherfam', TRUE)",
      [prvMirrorInOther],
    );
    await t.db.query(
      "INSERT INTO spouse_links (person_id, spouse_id, status, confidence, family_id) VALUES ($1, $2, 'CURRENT', 'VERIFIED', $3)",
      [rupaId, prvMirrorInOther, otherFam],
    );
    const rupaUser = await t.f.account({
      personalProfile: { fullName: 'Rupa Otherfam', nameLanguage: 'en', birthDate: { calendar: 'AD', value: '1982-01-01' } },
    });
    await t.db.query("INSERT INTO user_roles (user_id, role, branch_id) VALUES ($1, 'VERIFIED_MEMBER', $2)", [rupaUser, otherBranch]);
    await t.f.link(rupaUser, rupaId);
    await startMembership(t.db, rupaUser, rupaId);
    await t.db.query("UPDATE family_memberships SET role = 'OWNER' WHERE account_id = $1", [rupaUser]);
    await syncFamilyAdminRoles(t.db, rupaUser, otherFam);
    otherOwner = { userId: rupaUser, personId: rupaId, token: await t.f.token(rupaUser) };

    const rupaMirrorInDorvan = await t.person('Prvrupa', 'FEMALE', 'LIVING', '1982-01-01');
    await t.marry('Prvadmin', 'Prvrupa');
    expect(rupaMirrorInDorvan).toBeTruthy();

    const asked = (await t.must(otherOwner, 'post', '/family-connections', {})) as { connectionId: string; code: string };
    connectionId = asked.connectionId;
    await t.must(t.who.Prvadmin, 'post', '/family-connections/answer', { code: asked.code, accept: true, familyId: t.family });
  }, 240000);

  afterAll(async () => {
    await t?.close();
    if (beforeConnect === undefined) delete process.env.FAMILIES_CONNECT_ENABLED;
    else process.env.FAMILIES_CONNECT_ENABLED = beforeConnect;
  });

  it('3a. newcomer waiting list hides names from a private branch once it closes', async () => {
    const beforeLink = await t.call(newcomerLink, 'get', '/newcomers/waiting');
    const beforeInvite = await t.call(newcomerInvite, 'get', '/newcomers/waiting');
    expect(beforeLink.status).toBe(200);
    expect(beforeInvite.status).toBe(200);
    expect(JSON.stringify(beforeLink.body)).toContain('Prvadmin Madeup');
    expect(JSON.stringify(beforeInvite.body)).toContain('Prvadmin Madeup');

    await close();

    const afterLink = await t.call(newcomerLink, 'get', '/newcomers/waiting');
    const afterInvite = await t.call(newcomerInvite, 'get', '/newcomers/waiting');
    expect(afterLink.status).toBe(200);
    expect(afterInvite.status).toBe(200);
    // The newcomer still sees their own waiting request, without the hidden person's name.
    expect(afterLink.body.items).toHaveLength(1);
    expect(afterLink.body.items[0].kind).toBe('LINK');
    expect(afterLink.body.items[0].name).toBeUndefined();
    expect(JSON.stringify(afterLink.body)).not.toContain('Prvadmin');

    expect(afterInvite.body.items).toHaveLength(1);
    expect(afterInvite.body.items[0].kind).toBe('INVITE');
    expect(afterInvite.body.items[0].name).toBeUndefined();
    expect(JSON.stringify(afterInvite.body)).not.toContain('Prvadmin');
  });

  it('3b. a pending family connection hides the answering person name from an outsider, not from the branch itself', async () => {
    await close();

    const otherList = (await t.must(otherOwner, 'get', '/family-connections')).connections as Array<Record<string, any>>;
    const pending = otherList.find((c) => c.connectionId === connectionId);
    expect(pending).toBeDefined();
    expect(pending!.state).toBe('WAITING_CONFIRMATION');
    expect(pending!.otherSideSays).toMatchObject({
      personNameEnglish: null,
      personNameNepali: null,
      familyNameEnglish: 'Dorvan family',
    });
    expect(JSON.stringify(pending)).not.toContain('Prvadmin');

    // The owner outside the private branch must not see the connection entry (even from the service directly).
    const ownerServiceList = await t.f.app.get(FamilyConnectionsService).list(t.who.Pokowner.userId);
    expect(ownerServiceList.connections.find((c) => c.connectionId === connectionId)).toBeUndefined();

    // The person himself (inside the private branch) still sees his own pending connection and name.
    const selfList = (await t.must(t.who.Prvadmin, 'get', '/family-connections')).connections as Array<Record<string, any>>;
    const mine = selfList.find((c) => c.connectionId === connectionId);
    expect(mine).toBeDefined();
    expect(mine!.personNameEnglish).toBe('Prvadmin Madeup');
  });
});
