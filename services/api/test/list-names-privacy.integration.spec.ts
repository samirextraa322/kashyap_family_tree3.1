import { ThrottlerStorage } from '@nestjs/throttler';
import { Role } from '@kashyap/contracts';
import { startMembership } from '../src/database/repositories/families';
import { twoFamilies, TwoFamilies } from './helpers/two-families';

/**
 * Display names on GET /claims/mine and GET /calendar/events/:id/history:
 * shown when the viewer may see that person, omitted when they may not, across families, or for deleted accounts.
 */
describe('Name visibility on own claims and calendar event history', () => {
  let t: TwoFamilies;
  const startsAt = () => new Date(Date.now() + 5 * 86_400_000 + 20_700_000).toISOString();

  beforeAll(async () => {
    t = await twoFamilies('list_names_privacy');
    jest
      .spyOn(t.f.moduleRef.get<ThrottlerStorage>(ThrottlerStorage, { strict: false }), 'increment')
      .mockResolvedValue({ totalHits: 1, timeToExpire: 60, isBlocked: false, timeToBlockExpire: 0 });
  }, 180000);

  afterAll(async () => {
    await t?.close();
  });

  const addName = (personId: string, language: 'ne' | 'en', firstName: string, lastName: string, fullName: string) =>
    t.db.query(
      `INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary)
       VALUES($1,$2,$3,$4,$5,TRUE)`,
      [personId, language, firstName, lastName, fullName],
    );

  // Closed ones: a member may have only one open claim.
  const addClaim = (claimantUserId: string, targetPersonId: string) =>
    t.id(
      `INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description,statement_of_truth)
       VALUES($1,$2,'REJECTED','Fictional claim',TRUE) RETURNING id`,
      [targetPersonId, claimantUserId],
    );

  describe('GET /claims/mine', () => {
    it('returns Nepali and English names when visible, omits them when hidden, minor, or absent', async () => {
      await addName(t.A.father, 'ne', 'जालबुबा', 'काल्पनिक', 'जालबुबा काल्पनिक');
      const visibleClaim = await addClaim(t.A.asha.userId, t.A.father);

      const hiddenPerson = await t.f.person('ZalHidden Zalkul', { visibility: 'IMMEDIATE_FAMILY' });
      await addName(hiddenPerson, 'ne', 'जालनिजी', 'काल्पनिक', 'जालनिजी काल्पनिक');
      const hiddenClaim = await addClaim(t.A.asha.userId, hiddenPerson);

      const minorPerson = await t.f.person('ZalMinor Zalkul', { visibility: 'PUBLIC', birth: '2015-01-01' });
      await addName(minorPerson, 'ne', 'जालबालक', 'काल्पनिक', 'जालबालक काल्पनिक');
      const minorClaim = await addClaim(t.A.asha.userId, minorPerson);

      const neOnlyPerson = await t.id(
        `INSERT INTO persons(gender,living_status,branch_id,family_id,generation,birth_date_ad,profile_visibility,version)
         VALUES('FEMALE','LIVING',$1,(SELECT family_id FROM branches WHERE id=$1),3,'1985-01-01','PUBLIC',1) RETURNING id`,
        [t.A.branch],
      );
      await addName(neOnlyPerson, 'ne', 'जालनेपाली', 'काल्पनिक', 'जालनेपाली काल्पनिक');
      const neOnlyClaim = await addClaim(t.A.asha.userId, neOnlyPerson);

      for (const url of ['/claims/mine', '/claims/mine?paged=true']) {
        const res = await t.call(t.A.asha, 'get', url);
        expect(res.status).toBe(200);
        const items: Array<Record<string, unknown>> = Array.isArray(res.body) ? res.body : res.body.items;
        const byId = new Map(items.map((row) => [row.id as string, row]));

        expect(byId.get(visibleClaim)).toMatchObject({
          targetPersonNameNepali: 'जालबुबा काल्पनिक',
          targetPersonNameEnglish: 'ZalFather Zalkul',
        });

        expect(byId.get(neOnlyClaim)).toMatchObject({
          targetPersonNameNepali: 'जालनेपाली काल्पनिक',
        });
        expect(byId.get(neOnlyClaim)).not.toHaveProperty('targetPersonNameEnglish');

        for (const id of [hiddenClaim, minorClaim]) {
          expect(byId.get(id)).not.toHaveProperty('targetPersonNameNepali');
          expect(byId.get(id)).not.toHaveProperty('targetPersonNameEnglish');
        }
        const text = JSON.stringify(items);
        expect(text).not.toContain('ZalHidden');
        expect(text).not.toContain('जालनिजी');
        expect(text).not.toContain('ZalMinor');
        expect(text).not.toContain('जालबालक');
      }
    });

    it('omits target names across families, even for a SUPER_ADMIN or for a PUBLIC person', async () => {
      const publicB = await t.id(
        `INSERT INTO persons(gender,living_status,branch_id,family_id,generation,birth_date_ad,profile_visibility,version)
         VALUES('MALE','LIVING',$1,$2,3,'1980-01-01','PUBLIC',1) RETURNING id`,
        [t.B.branch, t.B.family],
      );
      await addName(publicB, 'en', 'Bempublic', 'Madeup-Rai', 'Bempublic Madeup-Rai');
      const chiefClaim = await addClaim(t.A.chief.userId, publicB);

      const chiefRes = await t.call(t.A.chief, 'get', '/claims/mine');
      expect(chiefRes.status).toBe(200);
      const chiefRow = (chiefRes.body as Array<Record<string, unknown>>).find((r) => r.id === chiefClaim);
      expect(chiefRow).toBeDefined();
      expect(chiefRow).not.toHaveProperty('targetPersonNameNepali');
      expect(chiefRow).not.toHaveProperty('targetPersonNameEnglish');
      expect(JSON.stringify(chiefRes.body)).not.toContain('Bempublic');

      const ownBClaim = await addClaim(t.B.member.userId, t.B.people.Bemowner);
      const crossBClaim = await addClaim(t.B.member.userId, t.A.open.personId);

      const memberRes = await t.call(t.B.member, 'get', '/claims/mine');
      expect(memberRes.status).toBe(200);
      const rows = memberRes.body as Array<Record<string, unknown>>;
      const ownRow = rows.find((r) => r.id === ownBClaim);
      const crossRow = rows.find((r) => r.id === crossBClaim);

      expect(ownRow).toMatchObject({ targetPersonNameEnglish: 'Bemowner Madeup-Rai' });
      expect(ownRow).not.toHaveProperty('targetPersonNameNepali');
      expect(crossRow).not.toHaveProperty('targetPersonNameNepali');
      expect(crossRow).not.toHaveProperty('targetPersonNameEnglish');
      expect(t.seenIn(JSON.stringify(memberRes.body), t.A.open.personId)).toEqual([]);
    });

    it('lets an unlinked newcomer see a PUBLIC adult name in their family, but not a VERIFIED_COMMUNITY one', async () => {
      const newcomer = await t.B.newcomer('Bemnew');
      const publicAdultB = await t.id(
        `INSERT INTO persons(gender,living_status,branch_id,family_id,generation,birth_date_ad,profile_visibility,version)
         VALUES('FEMALE','LIVING',$1,$2,3,'1982-01-01','PUBLIC',1) RETURNING id`,
        [t.B.branch, t.B.family],
      );
      await addName(publicAdultB, 'en', 'Bemopen', 'Madeup-Rai', 'Bemopen Madeup-Rai');

      const openClaim = await addClaim(newcomer.userId, publicAdultB);
      const hiddenClaim = await addClaim(newcomer.userId, t.B.people.Bemcousin);

      const res = await t.call(newcomer, 'get', '/claims/mine');
      expect(res.status).toBe(200);
      const byId = new Map((res.body as Array<Record<string, unknown>>).map((r) => [r.id as string, r]));
      expect(byId.get(openClaim)).toMatchObject({ targetPersonNameEnglish: 'Bemopen Madeup-Rai' });
      expect(byId.get(hiddenClaim)).not.toHaveProperty('targetPersonNameNepali');
      expect(byId.get(hiddenClaim)).not.toHaveProperty('targetPersonNameEnglish');
    });
  });

  describe('GET /calendar/events/:id/history', () => {
    const makeBranchAdmin = async (enName: string, neName: string, visibility: string) => {
      const made = await t.f.member(`${enName} Zalkul`, { visibility });
      await startMembership(t.db, made.userId, made.personId);
      await addName(made.personId, 'ne', neName, 'काल्पनिक', `${neName} काल्पनिक`);
      await t.db.query('UPDATE user_roles SET role=$2 WHERE user_id=$1', [made.userId, Role.BRANCH_ADMIN]);
      return { ...made, token: await t.f.token(made.userId) };
    };

    it('includes display name only for visible, active, same-family actors and never leaks extra ids, phone, or email', async () => {
      const publicEditor = await makeBranchAdmin('ZalPublicEditor', 'जालसम्पादक', 'PUBLIC');
      const privateEditor = await makeBranchAdmin('ZalPrivateEditor', 'जालनिजी', 'IMMEDIATE_FAMILY');
      const deletedEditor = await makeBranchAdmin('ZalDeletedEditor', 'जालमेटिएको', 'PUBLIC');

      const created = await t.must(t.A.asha, 'post', '/calendar/events', {
        title: 'ZalHistoryEvent',
        description: 'Fictional event',
        location: 'ZalPlace',
        eventType: 'GENERAL_EVENT',
        audienceScope: 'BRANCH',
        branchId: t.A.branch,
        startsAt: startsAt(),
        reminderOffsets: [],
      });
      const eventId = created.id as string;

      await t.must(publicEditor, 'patch', `/calendar/events/${eventId}`, { version: 1, title: 'ZalHistoryEvent v2' });
      await t.must(privateEditor, 'patch', `/calendar/events/${eventId}`, { version: 2, title: 'ZalHistoryEvent v3' });
      await t.must(deletedEditor, 'patch', `/calendar/events/${eventId}`, { version: 3, title: 'ZalHistoryEvent v4' });

      await t.db.query('UPDATE user_accounts SET deleted_at = NOW() WHERE id = $1', [deletedEditor.userId]);
      await t.db.query(
        `INSERT INTO calendar_event_revisions(event_id,version,actor_id,actor_kind,action,reason,snapshot)
         VALUES($1,5,NULL,'SYSTEM','CALENDAR_EVENT_UPDATED','Fictional system update','{}'::jsonb)`,
        [eventId],
      );

      // Non-manager guest cannot read event history.
      const guestRes = await t.call(t.A.bina, 'get', `/calendar/events/${eventId}/history`);
      expect(guestRes.status).toBe(404);

      const hostRes = await t.call(t.A.asha, 'get', `/calendar/events/${eventId}/history`);
      expect(hostRes.status).toBe(200);
      const byVersion = new Map<number, Record<string, unknown>>(
        (hostRes.body as Array<Record<string, unknown>>).map((row) => [row.version as number, row]),
      );

      const allowedKeys = new Set([
        'version', 'action', 'actorId', 'actorKind', 'reason', 'snapshot', 'createdAt', 'audienceEvidence',
        'actorNameNepali', 'actorNameEnglish',
      ]);
      for (const row of byVersion.values()) {
        for (const key of Object.keys(row)) expect(allowedKeys.has(key)).toBe(true);
      }

      expect(byVersion.get(1)).toMatchObject({ actorNameEnglish: 'ZalAsha Zalkul' });
      expect(byVersion.get(2)).toMatchObject({
        actorNameNepali: 'जालसम्पादक काल्पनिक',
        actorNameEnglish: 'ZalPublicEditor Zalkul',
      });
      for (const v of [3, 4, 5]) {
        expect(byVersion.get(v)).not.toHaveProperty('actorNameNepali');
        expect(byVersion.get(v)).not.toHaveProperty('actorNameEnglish');
      }

      const raw = JSON.stringify(hostRes.body);
      expect(raw).not.toContain('ZalPrivateEditor');
      expect(raw).not.toContain('जालनिजी');
      expect(raw).not.toContain('ZalDeletedEditor');
      expect(raw).not.toContain('जालमेटिएको');
      expect(raw).not.toContain('+977');
      expect(raw).not.toContain('@');
      for (const pid of [publicEditor.personId, privateEditor.personId, deletedEditor.personId]) {
        expect(raw).not.toContain(pid);
      }

      // The private editor may still see their own name, but never the deleted editor's.
      const privateRes = await t.call(privateEditor, 'get', `/calendar/events/${eventId}/history`);
      expect(privateRes.status).toBe(200);
      const privByVersion = new Map<number, Record<string, unknown>>(
        (privateRes.body as Array<Record<string, unknown>>).map((row) => [row.version as number, row]),
      );
      expect(privByVersion.get(3)).toMatchObject({
        actorNameNepali: 'जालनिजी काल्पनिक',
        actorNameEnglish: 'ZalPrivateEditor Zalkul',
      });
      expect(privByVersion.get(4)).not.toHaveProperty('actorNameNepali');
      expect(privByVersion.get(4)).not.toHaveProperty('actorNameEnglish');
    });

    it('hides history and actor names across families', async () => {
      const eventB = await t.must(t.B.owner, 'post', '/calendar/events', {
        title: 'BemHistoryEvent',
        description: 'Fictional B event',
        location: 'BemPlace',
        eventType: 'GENERAL_EVENT',
        audienceScope: 'BRANCH',
        branchId: t.B.branch,
        startsAt: startsAt(),
        reminderOffsets: [],
      });
      const eventBId = eventB.id as string;

      // Cross-family SUPER_ADMIN cannot read Family B event history.
      const crossRes = await t.call(t.A.chief, 'get', `/calendar/events/${eventBId}/history`);
      expect(crossRes.status).toBe(404);

      // Even if a Family A person is added as a member/branch-admin of Family B and edits eventB,
      // Family B's owner must not be told that Family A person's name.
      await t.db.query('INSERT INTO family_memberships(account_id,family_id) VALUES($1,$2)', [t.A.open.userId, t.B.family]);
      await t.db.query('INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,$2,$3)', [t.A.open.userId, Role.BRANCH_ADMIN, t.B.branch]);
      try {
        await t.must(t.A.open, 'patch', `/calendar/events/${eventBId}`, {
          version: 1,
          title: 'BemHistoryEvent v2',
          familyId: t.B.family,
        });
        const ownerRes = await t.call(t.B.owner, 'get', `/calendar/events/${eventBId}/history`);
        expect(ownerRes.status).toBe(200);
        const byVersion = new Map<number, Record<string, unknown>>(
          (ownerRes.body as Array<Record<string, unknown>>).map((row) => [row.version as number, row]),
        );
        expect(byVersion.get(1)).toMatchObject({ actorNameEnglish: 'Bemowner Madeup-Rai' });
        expect(byVersion.get(2)).not.toHaveProperty('actorNameNepali');
        expect(byVersion.get(2)).not.toHaveProperty('actorNameEnglish');
        // `actorId` already carries the editing account UUID (existing contract); nothing else from family A may appear.
        expect(t.seenIn(JSON.stringify(ownerRes.body), t.A.open.userId)).toEqual([]);
      } finally {
        await t.db.query('DELETE FROM user_roles WHERE user_id=$1 AND branch_id=$2', [t.A.open.userId, t.B.branch]);
        await t.db.query('DELETE FROM family_memberships WHERE account_id=$1 AND family_id=$2', [t.A.open.userId, t.B.family]);
      }
    });
  });
});
