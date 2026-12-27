import { Role } from '@kashyap/contracts';
import { GenealogyService } from '../src/modules/genealogy/genealogy.service';
import { branchFamily, BranchFamily } from './helpers/branch-family';
import { familyFixture, FamilyFixture, Member } from './helpers/family-fixture';
import { startedFamilies, StartedFamilies } from './helpers/started-families';

/**
 * Fictional integration tests for `siblings` on GET /genealogy/people/:id and GenealogyService.getPersonById.
 * Covers link qualification, deduplication, privacy engine, protected minors, private branches, hidden parents,
 * and connected-family visitors.
 */
describe('Person siblings on getPersonById (PostgreSQL)', () => {
  describe('same family rules, minors, and hidden parents', () => {
    let f: FamilyFixture;
    let genealogy: GenealogyService;
    let me: Member;
    let outsider: Member;
    let admin: Member;
    let father: string;
    let mother: string;
    let hiddenParent: string;
    let halfSibOne: string;
    let fullSib: string;
    let adoptiveSib: string;
    let unverifiedMineSib: string;
    let unverifiedTheirsSib: string;
    let stepSib: string;
    let fosterSib: string;
    let archivedSib: string;
    let minorSib: string;
    let onlyViaHiddenParentSib: string;
    let viaHiddenAndVisibleParentSib: string;

    const linkParent = (parentId: string, childId: string, type = 'BIOLOGICAL', confidence = 'VERIFIED') =>
      f.db.query(
        'INSERT INTO parent_links (parent_id, child_id, parent_type, confidence) VALUES ($1, $2, $3, $4)',
        [parentId, childId, type, confidence],
      );

    beforeAll(async () => {
      f = await familyFixture('person_siblings_main');
      genealogy = f.moduleRef.get(GenealogyService);

      me = await f.member('Me Fictional', { visibility: 'PUBLIC' });
      // Outsider is verified member NOT connected to `me` (different component in graph).
      outsider = await f.member('Outsider Fictional', { visibility: 'PUBLIC' });
      const adminUserId = await f.account(null, Role.SUPER_ADMIN);
      const adminPersonId = await f.person('Admin Fictional', { visibility: 'PUBLIC' });
      await f.link(adminUserId, adminPersonId);
      admin = { userId: adminUserId, personId: adminPersonId };

      father = await f.person('Father Fictional', { gender: 'MALE', visibility: 'PUBLIC' });
      mother = await f.person('Mother Fictional', { gender: 'FEMALE', visibility: 'PUBLIC' });
      hiddenParent = await f.person('HiddenParent Fictional', { gender: 'FEMALE', visibility: 'IMMEDIATE_FAMILY' });

      await linkParent(father, me.personId, 'BIOLOGICAL', 'VERIFIED');
      await linkParent(mother, me.personId, 'BIOLOGICAL', 'VERIFIED');
      await linkParent(hiddenParent, me.personId, 'BIOLOGICAL', 'VERIFIED');

      // Shared one parent (father)
      halfSibOne = await f.person('HalfOne Fictional', { visibility: 'PUBLIC' });
      await linkParent(father, halfSibOne, 'BIOLOGICAL', 'VERIFIED');

      // Shared two parents (father + mother) -> must appear ONCE
      fullSib = await f.person('FullSib Fictional', { visibility: 'PUBLIC' });
      await linkParent(father, fullSib, 'BIOLOGICAL', 'VERIFIED');
      await linkParent(mother, fullSib, 'BIOLOGICAL', 'VERIFIED');

      // Adoptive link -> included
      adoptiveSib = await f.person('AdoptiveSib Fictional', { visibility: 'PUBLIC' });
      await linkParent(father, adoptiveSib, 'ADOPTIVE', 'VERIFIED');

      // Unverified link on sibling's side -> absent
      unverifiedTheirsSib = await f.person('UnverTheirs Fictional', { visibility: 'PUBLIC' });
      await linkParent(father, unverifiedTheirsSib, 'BIOLOGICAL', 'UNVERIFIED');

      // Unverified link on me's side -> absent
      const unverParent = await f.person('UnverParent Fictional', { visibility: 'PUBLIC' });
      await linkParent(unverParent, me.personId, 'BIOLOGICAL', 'UNVERIFIED');
      unverifiedMineSib = await f.person('UnverMine Fictional', { visibility: 'PUBLIC' });
      await linkParent(unverParent, unverifiedMineSib, 'BIOLOGICAL', 'VERIFIED');

      // Step parent type -> absent
      stepSib = await f.person('StepSib Fictional', { visibility: 'PUBLIC' });
      await linkParent(father, stepSib, 'STEP', 'VERIFIED');

      // Foster parent type -> absent
      fosterSib = await f.person('FosterSib Fictional', { visibility: 'PUBLIC' });
      await linkParent(father, fosterSib, 'FOSTER', 'VERIFIED');

      // Archived sibling -> absent (even for admin)
      archivedSib = await f.person('ArchivedSib Fictional', { visibility: 'PUBLIC' });
      await linkParent(father, archivedSib, 'BIOLOGICAL', 'VERIFIED');
      await f.db.query('UPDATE persons SET is_archived = TRUE WHERE id = $1', [archivedSib]);

      // Protected minor sibling (even if profile_visibility = PUBLIC)
      minorSib = await f.person('MinorSib Fictional', { visibility: 'PUBLIC', birth: '2018-01-01' });
      await f.db.query('UPDATE persons SET is_minor_protected = TRUE WHERE id = $1', [minorSib]);
      await linkParent(father, minorSib, 'BIOLOGICAL', 'VERIFIED');

      // Sibling known ONLY through hidden parent
      onlyViaHiddenParentSib = await f.person('OnlyHidden Fictional', { visibility: 'PUBLIC' });
      await linkParent(hiddenParent, onlyViaHiddenParentSib, 'BIOLOGICAL', 'VERIFIED');

      // Sibling sharing hidden parent AND visible mother -> must appear ONCE
      viaHiddenAndVisibleParentSib = await f.person('HiddenAndVis Fictional', { visibility: 'PUBLIC' });
      await linkParent(hiddenParent, viaHiddenAndVisibleParentSib, 'BIOLOGICAL', 'VERIFIED');
      await linkParent(mother, viaHiddenAndVisibleParentSib, 'BIOLOGICAL', 'VERIFIED');
    }, 180000);

    afterAll(async () => {
      if (f) await f.close();
    });

    it('returns verified biological/adoptive siblings once each, excluding self, unverified, step/foster, and archived', async () => {
      const detail = await genealogy.getPersonById(me.personId, {
        userId: me.userId,
        personId: me.personId,
        roles: [Role.VERIFIED_MEMBER],
        branchIds: [f.branchId],
        isVerifiedMember: true,
      });

      const ids = (detail.siblings ?? []).map((s) => s.personId);
      expect(ids).toContain(halfSibOne);
      expect(ids).toContain(fullSib);
      expect(ids).toContain(adoptiveSib);
      expect(ids).toContain(minorSib); // viewer is CLOSE circle of own sibling
      expect(ids).toContain(onlyViaHiddenParentSib); // viewer is CLOSE circle of hiddenParent
      expect(ids).toContain(viaHiddenAndVisibleParentSib);

      // Shared two parents appears exactly once
      expect(ids.filter((id) => id === fullSib)).toHaveLength(1);
      expect(ids.filter((id) => id === viaHiddenAndVisibleParentSib)).toHaveLength(1);

      // Never self, unverified, step, foster, or archived
      expect(ids).not.toContain(me.personId);
      expect(ids).not.toContain(unverifiedTheirsSib);
      expect(ids).not.toContain(unverifiedMineSib);
      expect(ids).not.toContain(stepSib);
      expect(ids).not.toContain(fosterSib);
      expect(ids).not.toContain(archivedSib);

      // Same shape as children
      for (const s of detail.siblings ?? []) {
        expect(s).toEqual(
          expect.objectContaining({
            id: expect.any(String),
            personId: expect.any(String),
            parentType: expect.stringMatching(/^(BIOLOGICAL|ADOPTIVE)$/),
            person: expect.objectContaining({ id: s.personId }),
          }),
        );
      }

      // No count reveals hidden/filtered siblings
      expect(Object.keys(detail).some((k) => /sibling.*count/i.test(k))).toBe(false);
    });

    it('hides archived siblings even from a super admin', async () => {
      const detail = await genealogy.getPersonById(me.personId, {
        userId: admin.userId,
        personId: admin.personId,
        roles: [Role.SUPER_ADMIN],
        isVerifiedMember: true,
      });
      const ids = (detail.siblings ?? []).map((s) => s.personId);
      expect(ids).not.toContain(archivedSib);
    });

    it('hides protected minor siblings and siblings known only through a hidden parent from an outsider', async () => {
      const detail = await genealogy.getPersonById(me.personId, {
        userId: outsider.userId,
        personId: outsider.personId,
        roles: [Role.VERIFIED_MEMBER],
        branchIds: [f.branchId],
        isVerifiedMember: true,
      });

      const parentIds = detail.parents.map((p) => p.personId);
      expect(parentIds).not.toContain(hiddenParent);

      const ids = (detail.siblings ?? []).map((s) => s.personId);
      // Visible public adult siblings through visible parents appear
      expect(ids).toContain(halfSibOne);
      expect(ids).toContain(fullSib);
      expect(ids).toContain(adoptiveSib);
      // Shares hiddenParent AND visible mother -> still visible once
      expect(ids.filter((id) => id === viaHiddenAndVisibleParentSib)).toHaveLength(1);

      // Protected minor MUST NOT appear to outsider
      expect(ids).not.toContain(minorSib);
      // Sibling known ONLY through hiddenParent MUST NOT appear
      expect(ids).not.toContain(onlyViaHiddenParentSib);
    });
  });

  describe('private branch wall', () => {
    let t: BranchFamily;
    let dharan: string;
    let pokhara: string;
    let sharedParent: string;
    let prvSibling: string;
    let openPerson: string;
    let openSibling: string;
    let hiddenOnlyParent: string;
    let openChildOfHiddenParent: string;

    beforeAll(async () => {
      t = await branchFamily('person_siblings_branch');
      ({ pokhara, dharan } = await t.branches());
      await t.must(t.who.Pokowner, 'post', `/family-branches/${dharan}/admins`, { personId: t.p.Prvadmin });
      await t.must(t.who.Prvadmin, 'post', `/family-branches/${dharan}/privacy`, { private: true });

      // Outside-visible parent with an outside child (openPerson), an outside sibling (openSibling),
      // and a child placed inside the private branch (prvSibling).
      sharedParent = t.p.Topgrand;
      openPerson = await t.person('OpenOne', 'MALE', 'LIVING', '1980-01-01');
      openSibling = await t.person('OpenSib', 'MALE', 'LIVING', '1982-01-01');
      prvSibling = t.p.Prvadmin;
      await t.db.query("UPDATE persons SET profile_visibility = 'PUBLIC' WHERE id = ANY($1::uuid[])", [
        [openPerson, openSibling],
      ]);
      await t.db.query(
        "INSERT INTO parent_links (parent_id, child_id, parent_type, confidence, family_id) VALUES ($1, $2, 'BIOLOGICAL', 'VERIFIED', $3) ON CONFLICT DO NOTHING",
        [sharedParent, openPerson, t.family],
      );
      await t.db.query(
        "INSERT INTO parent_links (parent_id, child_id, parent_type, confidence, family_id) VALUES ($1, $2, 'BIOLOGICAL', 'VERIFIED', $3) ON CONFLICT DO NOTHING",
        [sharedParent, openSibling, t.family],
      );
      // Prvadmin is inside the private branch dharan; make them share Topgrand via verified link.
      await t.db.query(
        "INSERT INTO parent_links (parent_id, child_id, parent_type, confidence, family_id) VALUES ($1, $2, 'BIOLOGICAL', 'VERIFIED', $3) ON CONFLICT DO NOTHING",
        [sharedParent, prvSibling, t.family],
      );

      // A parent inside the private branch (hidden from Poksis), who also has a link to a child
      // NOT directly in the private branch (a branch root stops downward inheritance in branch-wall.ts).
      hiddenOnlyParent = t.p.Prvuncle;
      openChildOfHiddenParent = await t.person('OpenViaHidden', 'MALE', 'LIVING', '1984-01-01');
      await t.db.query("UPDATE persons SET profile_visibility = 'PUBLIC' WHERE id = $1", [openChildOfHiddenParent]);
      await t.db.query(
        "INSERT INTO parent_links (parent_id, child_id, parent_type, confidence, family_id) VALUES ($1, $2, 'BIOLOGICAL', 'VERIFIED', $3) ON CONFLICT DO NOTHING",
        [hiddenOnlyParent, openPerson, t.family],
      );
      await t.db.query(
        "INSERT INTO parent_links (parent_id, child_id, parent_type, confidence, family_id) VALUES ($1, $2, 'BIOLOGICAL', 'VERIFIED', $3) ON CONFLICT DO NOTHING",
        [hiddenOnlyParent, openChildOfHiddenParent, t.family],
      );
      // Make openPerson and openChildOfHiddenParent roots of an open branch so branch-wall doesn't pull them into dharan.
      await t.db.query(
        'INSERT INTO family_branch_roots (branch_id, person_id, is_first, family_id) VALUES ($1, $2, FALSE, $3), ($1, $4, FALSE, $3)',
        [pokhara, openPerson, t.family, openChildOfHiddenParent],
      );
    }, 180000);

    afterAll(async () => {
      if (t) await t.close();
    });

    it('hides private-branch siblings and siblings known only through a private-branch parent from outside', async () => {
      const answer = await t.call(t.who.Poksis, 'get', `/genealogy/people/${openPerson}`);
      expect(answer.status).toBe(200);
      const body = answer.body as { parents: Array<{ personId: string }>; siblings?: Array<{ personId: string }> };
      const parentIds = body.parents.map((p) => p.personId);
      const siblingIds = (body.siblings ?? []).map((s) => s.personId);

      // Open sibling via visible sharedParent appears
      expect(parentIds).toContain(sharedParent);
      expect(siblingIds).toContain(openSibling);

      // Private-branch sibling MUST NOT appear
      expect(siblingIds).not.toContain(prvSibling);

      // Private-branch parent MUST NOT appear, and sibling known ONLY through it MUST NOT appear
      expect(parentIds).not.toContain(hiddenOnlyParent);
      expect(siblingIds).not.toContain(openChildOfHiddenParent);
    });
  });

  describe('connected family visitor', () => {
    const prev = process.env.FAMILIES_CONNECT_ENABLED;
    let t: StartedFamilies;
    type Family = Awaited<ReturnType<StartedFamilies['start']>>;
    let A: Family;
    let B: Family;
    let bParent: string;
    let bAdultSib: string;
    let bMinorSib: string;
    let bUnverifiedSib: string;
    let bStepSib: string;
    let bHiddenParent: string;
    let bViaHiddenParentSib: string;

    beforeAll(async () => {
      process.env.FAMILIES_CONNECT_ENABLED = 'true';
      t = await startedFamilies('person_siblings_connect');
      A = await t.start('Sita Zalkul');
      B = await t.start('Bikram Bemrai');

      const bikramInA = await t.person(A.branch, 'Bikram Bemrai');
      const sitaInB = await t.person(B.branch, 'Sita Zalkul', '1980-01-01', 'FEMALE');
      await t.db.query("UPDATE persons SET gender = 'FEMALE' WHERE id = $1", [A.who.personId]);
      await t.db.query(
        "INSERT INTO spouse_links (person_id, spouse_id, status, confidence, family_id) SELECT $1, $2, 'CURRENT', 'VERIFIED', family_id FROM persons WHERE id = $1",
        [A.who.personId, bikramInA],
      );
      await t.db.query(
        "INSERT INTO spouse_links (person_id, spouse_id, status, confidence, family_id) SELECT $1, $2, 'CURRENT', 'VERIFIED', family_id FROM persons WHERE id = $1",
        [B.who.personId, sitaInB],
      );

      // Family B has a shared parent, an adult sibling, a minor sibling, an unverified sibling, a step sibling,
      // and a PRIVATE parent with a sibling connected ONLY through that hidden parent.
      bParent = await t.person(B.branch, 'Father Bemrai', '1950-01-01');
      bAdultSib = await t.person(B.branch, 'AdultSib Bemrai', '1985-01-01');
      bMinorSib = await t.person(B.branch, 'MinorSib Bemrai', '2018-01-01');
      bUnverifiedSib = await t.person(B.branch, 'UnverSib Bemrai', '1988-01-01');
      bStepSib = await t.person(B.branch, 'StepSib Bemrai', '1986-01-01');
      bHiddenParent = await t.person(B.branch, 'HiddenPar Bemrai', '1952-01-01', 'FEMALE');
      await t.db.query("UPDATE persons SET profile_visibility = 'PRIVATE' WHERE id = $1", [bHiddenParent]);
      bViaHiddenParentSib = await t.person(B.branch, 'ViaHiddenSib Bemrai', '1989-01-01');
      for (const [parent, child, type, conf] of [
        [bParent, B.who.personId, 'BIOLOGICAL', 'VERIFIED'],
        [bParent, bAdultSib, 'BIOLOGICAL', 'VERIFIED'],
        [bParent, bMinorSib, 'BIOLOGICAL', 'VERIFIED'],
        [bParent, bUnverifiedSib, 'BIOLOGICAL', 'UNVERIFIED'],
        [bParent, bStepSib, 'STEP', 'VERIFIED'],
        [bHiddenParent, B.who.personId, 'BIOLOGICAL', 'VERIFIED'],
        [bHiddenParent, bViaHiddenParentSib, 'BIOLOGICAL', 'VERIFIED'],
      ] as const) {
        await t.db.query(
          `INSERT INTO parent_links (parent_id, child_id, parent_type, confidence, family_id)
           SELECT $1, $2, $3, $4, family_id FROM persons WHERE id = $1`,
          [parent, child, type, conf],
        );
      }

      // Open the connection between A and B.
      const asked = (await t.must(A.who, 'post', '/family-connections', {})) as { connectionId: string; code: string };
      await t.must(B.who, 'post', '/family-connections/answer', { code: asked.code, accept: true });
      await t.must(A.who, 'post', `/family-connections/${asked.connectionId}/confirm`, { same: true });
      await t.db.query("UPDATE family_connections SET opens_at = CURRENT_TIMESTAMP - INTERVAL '1 second'");
    }, 180000);

    afterAll(async () => {
      await t?.close();
      if (prev === undefined) delete process.env.FAMILIES_CONNECT_ENABLED;
      else process.env.FAMILIES_CONNECT_ENABLED = prev;
    });

    it('shows only permitted adult verified siblings to a connected-family visitor', async () => {
      const answer = await t.call(A.who, 'get', `/genealogy/people/${B.who.personId}`);
      expect(answer.status).toBe(200);
      const body = answer.body as {
        parents: Array<{ personId: string }>;
        siblings?: Array<{ personId: string; person: { fromConnectedFamily?: boolean } }>;
      };
      const parentIds = body.parents.map((p) => p.personId);
      const ids = (body.siblings ?? []).map((s) => s.personId);

      expect(parentIds).not.toContain(bHiddenParent);
      expect(ids).toEqual([bAdultSib]);
      expect(body.siblings?.[0]?.person.fromConnectedFamily).toBe(true);
      expect(ids).not.toContain(bMinorSib);
      expect(ids).not.toContain(bUnverifiedSib);
      expect(ids).not.toContain(bStepSib);
      expect(ids).not.toContain(bViaHiddenParentSib);
      expect(ids).not.toContain(B.who.personId);
    });
  });
});
