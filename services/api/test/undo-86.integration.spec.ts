import * as request from 'supertest';
import { randomUUID } from 'crypto';
import { ThrottlerStorage } from '@nestjs/throttler';
import { Role, SpouseStatus } from '@kashyap/contracts';
import { familyFixture, FamilyFixture } from './helpers/family-fixture';
import { GenealogyService } from '../src/modules/genealogy/genealogy.service';

describe('UNDO-86 (PostgreSQL/HTTP)', () => {
  let f: FamilyFixture;
  let central: string, superAdmin: string, member: string, memberPerson: string, branchAdmin: string, adminId: string;
  const http = () => request(f.app.getHttpServer());
  const auth = (token: string) => ({ Authorization: `Bearer ${token}` });
  const reason = { reason: 'Fictional mistaken archive corrected' };
  const restore = (id: string, token = central) => http().post(`/genealogy/people/${id}/restore`).set(auth(token)).send(reason);
  const archive = (id: string) => http().post(`/genealogy/people/${id}/archive`).set(auth(central)).send({ reason: 'Fictional entry under review' });
  const archived = async () => {
    const id = await f.person('Fictional Undo Subject');
    await archive(id).expect(201);
    return id;
  };
  beforeAll(async () => {
    f = await familyFixture('undo86');
    jest.spyOn(f.moduleRef.get<ThrottlerStorage>(ThrottlerStorage, { strict: false }), 'increment')
      .mockResolvedValue({ totalHits: 1, timeToExpire: 60, isBlocked: false, timeToBlockExpire: 0 });
    const actor = async (role: Role) => {
      const id = await f.account(null, role);
      const person = await f.person(`Fictional Undo ${role}`);
      await f.link(id, person);
      return { id, person, token: await f.token(id) };
    };
    const a = await actor(Role.CENTRAL_ADMIN); central = a.token; adminId = a.id;
    superAdmin = (await actor(Role.SUPER_ADMIN)).token;
    const m = await actor(Role.VERIFIED_MEMBER); member = m.token; memberPerson = m.person;
    branchAdmin = (await actor(Role.BRANCH_ADMIN)).token;
  }, 90000);
  afterAll(async () => { if (f) await f.close(); });

  it('UNDO-86-I01 restore returns the person to permitted member search and tree, increments version and audits', async () => {
    // The member reads the tree from their own place; the subject is their child.
    const parent = memberPerson;
    const subject = await f.person('Fictional Undo Visible Subject');
    await f.parent(parent, subject);
    await archive(subject).expect(201);
    const search = () => http().get('/genealogy/search').query({ query: 'Fictional Undo Visible Subject' }).set(auth(member));
    expect((await search().expect(200)).body.items.map((p: { id: string }) => p.id)).not.toContain(subject);
    const tree = () => http().get(`/genealogy/people/${parent}/tree`).set(auth(member));
    expect(JSON.stringify((await tree().expect(200)).body)).not.toContain(subject);
    const before = (await f.db.query('SELECT version FROM persons WHERE id=$1', [subject])).rows[0].version;
    const graphBefore = (await f.db.query('SELECT graph_version FROM graph_state')).rows[0].graph_version;
    await restore(subject).expect(201);
    expect((await search().expect(200)).body.items.map((p: { id: string }) => p.id)).toContain(subject);
    expect(JSON.stringify((await tree().expect(200)).body)).toContain(subject);
    expect((await f.db.query('SELECT is_archived,archive_reason,version FROM persons WHERE id=$1', [subject])).rows[0])
      .toEqual({ is_archived: false, archive_reason: null, version: before + 1 });
    expect(BigInt((await f.db.query('SELECT graph_version FROM graph_state')).rows[0].graph_version)).toBeGreaterThan(BigInt(graphBefore));
    const audit = (await f.db.query("SELECT old_value,new_value FROM audit_outbox WHERE action='GENEALOGY_RESTORE_PERSON' AND entity_id=$1", [subject])).rows[0];
    expect(audit.old_value).toEqual({ is_archived: true, archive_reason: 'Fictional entry under review', version: before });
    expect(audit.new_value).toEqual({ is_archived: false, archive_reason: null, version: before + 1, reason: reason.reason });
  });
  it('UNDO-86-I02 directory can find and open an archived person for both restoring roles', async () => {
    const id = await archived();
    for (const token of [central, superAdmin]) {
      const list = await http().get('/genealogy/search').query({ includeArchived: true }).set(auth(token)).expect(200);
      expect(list.body.items).toEqual(expect.arrayContaining([expect.objectContaining({ id, isArchived: true })]));
      await http().get(`/genealogy/people/${id}`).set(auth(token)).expect(200);
    }
    const list = await http().get('/genealogy/search').query({ includeArchived: true }).set(auth(member)).expect(200);
    expect(list.body.items.map((p: { id: string }) => p.id)).not.toContain(id);
    await restore(id, superAdmin).expect(201);
  });
  it('UNDO-86-I03 rejects active, merged and erased records and missing reasons without changing them', async () => {
    await restore(await f.person('Fictional Active')).expect(409);
    const merged = await archived();
    await f.db.query('UPDATE persons SET archive_reason=$2 WHERE id=$1', [merged, `MERGED_INTO:${randomUUID()}`]);
    await restore(merged).expect(409);
    const erased = await archived();
    await f.db.query('UPDATE persons SET privacy_redacted_at=NOW() WHERE id=$1', [erased]);
    await restore(erased).expect(409);
    const id = await archived();
    await http().post(`/genealogy/people/${id}/restore`).set(auth(central)).send({ reason: ' ' }).expect(400);
    expect((await f.db.query('SELECT is_archived FROM persons WHERE id=ANY($1::uuid[])', [[merged, erased, id]])).rows.every(p => p.is_archived)).toBe(true);
  });
  it('UNDO-86-I04 a person comes back with their own account; a mismatch or an erase request is refused', async () => {
    const mine = await f.person('Fictional Undo Joined');
    const account = await f.account();
    await f.link(account, mine);
    await archive(mine).expect(201);
    await restore(mine).expect(201);
    expect((await f.db.query('SELECT is_archived,is_claimed,claimed_user_id FROM persons WHERE id=$1', [mine])).rows[0])
      .toEqual({ is_archived: false, is_claimed: true, claimed_user_id: account });

    const nobodys = await archived();
    await f.db.query('UPDATE persons SET is_claimed=TRUE,claimed_user_id=$2 WHERE id=$1', [nobodys, await f.account()]);
    await restore(nobodys).expect(409);
    const accountOnly = await archived();
    await f.db.query('UPDATE user_accounts SET person_id=$2 WHERE id=$1', [await f.account(), accountOnly]);
    await restore(accountOnly).expect(409);

    // A claim that waits or was taken back is no obstacle: it is decided on its own.
    for (const status of ['PENDING_TIER1', 'REVOKED']) {
      const id = await archived();
      await f.db.query(`INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description)
        VALUES($1,$2,$3,'Fictional claim')`, [id, await f.account(), status]);
      await restore(id).expect(201);
    }
  });
  it('UNDO-86-I05 wrong role, other branch and foreign family cannot restore; hidden ids have neutral refusals', async () => {
    const id = await archived();
    await restore(id, member).expect(403);
    await restore(id, branchAdmin).expect(403);
    const otherBranch = (await f.db.query("INSERT INTO branches(code,name_english,name_nepali) VALUES('UNDO86B','Fictional Other Branch','Fictional Other Branch') RETURNING id")).rows[0].id;
    const other = await archived();
    await f.db.query('UPDATE persons SET branch_id=$2 WHERE id=$1', [other, otherBranch]);
    await restore(other, branchAdmin).expect(403);
    const family = (await f.db.query("INSERT INTO families(name_english) VALUES('Fictional Foreign Undo Family') RETURNING id")).rows[0].id;
    const foreign = (await f.db.query('INSERT INTO persons(family_id,is_archived) VALUES($1,TRUE) RETURNING id', [family])).rows[0].id;
    const response = await restore(foreign);
    expect(response.status).toBe(404);
    const absent = await restore(randomUUID());
    expect(absent.status).toBe(404);
    expect(response.body).toEqual(absent.body);
    // The service repeats scope/authority even when called without the HTTP wall.
    await expect(f.moduleRef.get(GenealogyService).restorePerson(foreign, reason, { id: adminId, roles: [Role.CENTRAL_ADMIN] })).rejects.toMatchObject({ status: 404 });
  });
  it('UNDO-86-I06 two simultaneous restores: one wins, one refuses; second archive also refuses', async () => {
    const id = await archived();
    await archive(id).expect(409);
    const before = (await f.db.query('SELECT version FROM persons WHERE id=$1', [id])).rows[0].version;
    const results = await Promise.all([restore(id), restore(id)]);
    expect(results.map(r => r.status).sort()).toEqual([201, 409]);
    expect((await f.db.query('SELECT version FROM persons WHERE id=$1', [id])).rows[0].version).toBe(before + 1);
    expect((await f.db.query("SELECT id FROM audit_outbox WHERE entity_id=$1 AND action='GENEALOGY_RESTORE_PERSON'", [id])).rows).toHaveLength(1);
  });
  it('UNDO-86-I08 restore queues a ceremony even when its current basis no longer contains the person', async () => {
    const id = await archived();
    const host = (await f.db.query('SELECT person_id FROM user_accounts WHERE id=$1', [adminId])).rows[0].person_id;
    const guest = await f.person('Fictional Undo Guest');
    await f.parent(host, guest);
    await f.link(await f.account(null, Role.VERIFIED_MEMBER), guest);
    const preview = await http().post('/calendar/events/preview').set(auth(central)).send({
      audienceScope: 'INVITED_ONLY', audienceSelection: { type: 'DESCENDANTS', ancestorPersonId: host },
    }).expect(201);
    const event = await http().post('/calendar/events').set(auth(central)).send({
      title: 'Fictional Undo Ceremony', eventType: 'GENERAL_EVENT', audienceScope: 'INVITED_ONLY',
      startsAt: new Date(Date.now() + 86400_000 * 3).toISOString(), reminderOffsets: [60],
      audienceSelection: { type: 'DESCENDANTS', ancestorPersonId: host }, audiencePreviewId: preview.body.previewId,
    });
    expect({ status: event.status, body: event.status === 201 ? null : event.body }).toEqual({ status: 201, body: null });
    const basis = (await f.db.query('SELECT basis FROM calendar_audience_previews WHERE id=$1', [preview.body.previewId])).rows[0].basis;
    expect(JSON.stringify(basis)).not.toContain(id);
    await restore(id).expect(201);
    expect((await f.db.query('SELECT audience_stale_since FROM calendar_events WHERE id=$1', [event.body.id])).rows[0].audience_stale_since).not.toBeNull();
    expect((await f.db.query('SELECT event_id FROM calendar_audience_reresolve_jobs WHERE event_id=$1', [event.body.id])).rows).toHaveLength(1);
  });
  it('UNDO-86-I07 spouse status history records both status and retained BS date, including null for a new link', async () => {
    const a = await f.person('Fictional Spouse Alpha'), b = await f.person('Fictional Spouse Beta');
    const service = f.moduleRef.get(GenealogyService);
    const actor = { id: adminId, roles: [Role.CENTRAL_ADMIN] };
    await service.addSpouseLink(a, b, SpouseStatus.CURRENT, '2050-01-01', actor);
    await service.addSpouseLink(a, b, SpouseStatus.SEPARATED, undefined, actor);
    await service.addSpouseLink(a, b, SpouseStatus.DIVORCED, undefined, actor);
    const entries = (await f.db.query("SELECT old_value,new_value FROM audit_outbox WHERE entity_id=$1 AND action='GENEALOGY_ADD_SPOUSE_LINK' ORDER BY created_at,id", [`${a}_${b}`])).rows;
    expect(entries).toHaveLength(3);
    expect(entries.find(e => e.new_value.status === 'CURRENT').old_value).toBeNull();
    expect(entries.find(e => e.new_value.status === 'SEPARATED').old_value).toMatchObject({ status: 'CURRENT', marriageDateBs: '2050-01-01' });
    expect(entries.find(e => e.new_value.status === 'DIVORCED').old_value).toMatchObject({ status: 'SEPARATED', marriageDateBs: '2050-01-01' });
  });
});
