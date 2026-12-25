import { Test } from '@nestjs/testing';
import { INestApplication } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { randomUUID } from 'crypto';
import { readFileSync } from 'fs';
import { resolve } from 'path';
import { Role } from '@kashyap/contracts';
import { AppModule } from '../src/app.module';
import { DatabaseService } from '../src/database/database.service';
import { AuditOutboxRepository } from '../src/database/repositories/audit-outbox.repository';
import { UserRepository } from '../src/database/repositories/user.repository';
import { SessionRepository } from '../src/database/repositories/session.repository';
import { ClaimsService } from '../src/modules/claims/claims.service';
import { MemberDisputesService } from '../src/modules/claims/member-disputes.service';
import { PersonInvitationsService } from '../src/modules/claims/person-invitations.service';
import { ProfileService } from '../src/modules/profile/profile.service';
import { getJwtSecret, JWT_ISSUER, JWT_AUDIENCE, JWT_ALGORITHM } from '../src/modules/auth/auth.constants';
import { assertDatabaseIsolation, createDisposableDatabase, DisposableDatabase } from './helpers/disposable-db';

describe('Trusted exact-Person invitations in real PostgreSQL and HTTP', () => {
  let app: INestApplication, isolated: DisposableDatabase, db: DatabaseService, service: PersonInvitationsService, url: string;
  let branchA: string, branchB: string, issuer: any, outsider: any;
  const profile = { fullName: 'Fictional Invitation Member', nameLanguage: 'en', birthDate: { calendar: 'AD', value: '2000-02-29' } };
  async function account(role: Role = Role.REGISTERED_USER, branchId: string | null = null, complete = true) {
    const phone = `+97798${Math.floor(10000000 + Math.random() * 90000000)}`;
    const user = await app.get(UserRepository).findOrCreateByPhone(phone);
    await db.query('UPDATE user_accounts SET is_phone_verified=true WHERE id=$1', [user.id]);
    await app.get(UserRepository).assignRole(user.id, role, branchId);
    const email = `fictional-${randomUUID()}@example.test`;
    await db.query('INSERT INTO account_email_identities(email,user_id) VALUES($1,$2)', [email, user.id]);
    if (complete) await app.get(ProfileService).completePersonalProfile(user.id, profile);
    const session = await app.get(SessionRepository).createSession({ userId: user.id, refreshTokenHash: randomUUID(), devicePlatform: 'web', expiresAt: new Date(Date.now() + 3600000) });
    const token = app.get(JwtService).sign({ sub: user.id, sid: session.id, tokenType: 'access' },
      { secret: getJwtSecret(), issuer: JWT_ISSUER, audience: JWT_AUDIENCE, algorithm: JWT_ALGORITHM, expiresIn: '15m' });
    return { id: user.id, email, phone, token, roles: [role], roleAssignments: [{ role, branchId }], branchIds: branchId ? [branchId] : [], sessionId: session.id, phoneNumber: phone };
  }
  async function person(branch = branchA) { return (await db.query('INSERT INTO persons(branch_id) VALUES($1) RETURNING id', [branch])).rows[0].id; }
  async function issue(recipient: any, personId?: string, actor = issuer) {
    const target = personId || await person();
    const body = { creationKey: randomUUID(), personId: target, recipient: { channel: 'EMAIL' as const, value: recipient.email }, reason: 'Fictional independent exact-record review' };
    return { ...(await service.issue(actor, body)), body, personId: target };
  }
  beforeAll(async () => {
    isolated = await createDisposableDatabase('person_invites');
    process.env.DB_NAME = isolated.dbName;
    const module = await Test.createTestingModule({ imports: [AppModule] }).compile();
    app = module.createNestApplication(); await app.init(); await app.listen(0, '127.0.0.1'); url = await app.getUrl();
    db = app.get(DatabaseService); service = app.get(PersonInvitationsService);
    await assertDatabaseIsolation(db, isolated.dbName);
    branchA = (await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('INV_A','काल्पनिक','Fictional A') RETURNING id")).rows[0].id;
    branchB = (await db.query("INSERT INTO branches(code,name_nepali,name_english) VALUES('INV_B','काल्पनिक','Fictional B') RETURNING id")).rows[0].id;
    issuer = await account(Role.BRANCH_VERIFIER, branchA); outsider = await account(Role.BRANCH_VERIFIER, branchB);
  });
  afterAll(async () => { if (app) await app.close(); if (isolated) await isolated.drop(); });

  it('issues a hash-only expiring token once and atomically links the exact existing Person with scoped membership', async () => {
    const member = await account(), invitation = await issue(member);
    expect(invitation.token).toMatch(/^[A-Za-z0-9_-]{43}$/);
    const stored = (await db.query('SELECT * FROM person_link_invitations WHERE id=$1', [invitation.id])).rows[0];
    expect(stored.token_hash).toHaveLength(64);
    expect(JSON.stringify(stored)).not.toContain(invitation.token);
    expect(JSON.stringify(stored)).not.toContain(member.email);
    const retried = await service.issue(issuer, invitation.body);
    expect(retried.id).toBe(invitation.id); expect(retried.token).toBeUndefined(); expect(retried.tokenRecovery).toBe('REVOKE_AND_REISSUE');
    await expect(service.issue(issuer, { ...invitation.body, reason: 'Changed purpose' })).rejects.toMatchObject({ status: 409 });
    const result = await service.redeem(member, { token: invitation.token });
    expect(result).toEqual({ status: 'LINKED', personId: invitation.personId, alreadyRedeemed: false });
    const linked = (await db.query('SELECT person_id FROM user_accounts WHERE id=$1', [member.id])).rows[0];
    const owner = (await db.query('SELECT claimed_user_id,is_claimed FROM persons WHERE id=$1', [invitation.personId])).rows[0];
    expect(linked.person_id).toBe(invitation.personId); expect(owner).toEqual({ claimed_user_id: member.id, is_claimed: true });
    const roles = (await db.query('SELECT role,branch_id FROM user_roles WHERE user_id=$1', [member.id])).rows;
    expect(roles).toContainEqual({ role: 'VERIFIED_MEMBER', branch_id: branchA });
    expect(roles.some((r: any) => ['SUPER_ADMIN', 'BRANCH_ADMIN', 'BRANCH_VERIFIER'].includes(r.role))).toBe(false);
    expect(await service.redeem(member, { token: invitation.token })).toEqual({ ...result, alreadyRedeemed: true });
    const audit = (await db.query("SELECT new_value FROM audit_outbox WHERE entity_id=$1 AND action='PERSON_LINK_INVITATION_REDEEMED'", [invitation.id])).rows;
    expect(audit).toHaveLength(1); expect(JSON.stringify(audit)).not.toContain(invitation.token);
  });
  it('leaves a record of the join, so one made for the wrong person can be reported and undone', async () => {
    const member = await account(), invitation = await issue(member), relative = await account(Role.VERIFIED_MEMBER, branchA), root = await account(Role.SUPER_ADMIN);
    await service.redeem(member, { token: invitation.token });
    const relativePerson = await person();
    await db.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2', [relativePerson, relative.id]);
    await db.query('UPDATE persons SET claimed_user_id=$1,is_claimed=TRUE WHERE id=$2', [relative.id, relativePerson]);
    await db.query("INSERT INTO parent_links(parent_id,child_id,parent_type,confidence) VALUES($1,$2,'BIOLOGICAL','VERIFIED')", [relativePerson, invitation.personId]);
    const dispute = await app.get(MemberDisputesService).submit(invitation.personId, { ...relative, personId: relativePerson } as any, { submissionKey: randomUUID(), reason: 'Fictional: this is somebody else' });
    await app.get(ClaimsService).resolveDispute(dispute.id, root as any, { decision: 'RESOLVED', notes: 'Fictional check' } as any);
    expect((await db.query('SELECT person_id FROM user_accounts WHERE id=$1', [member.id])).rows[0].person_id).toBeNull();
    expect((await db.query("SELECT 1 FROM user_roles WHERE user_id=$1 AND role='VERIFIED_MEMBER'", [member.id])).rows).toEqual([]);
  });
  it('migration 142 gives joins from before it the same record, once', async () => {
    const member = await account(), invitation = await issue(member);
    await service.redeem(member, { token: invitation.token });
    await db.query('DELETE FROM profile_claims WHERE claimant_user_id=$1', [member.id]);
    const sql = readFileSync(resolve(__dirname, '../../../database/migrations/142_invitation_join_records.sql'), 'utf8');
    await db.query(sql); await db.query(sql);
    expect((await db.query('SELECT target_person_id,status,reviewed_by FROM profile_claims WHERE claimant_user_id=$1', [member.id])).rows)
      .toEqual([{ target_person_id: invitation.personId, status: 'APPROVED', reviewed_by: issuer.id }]);
  });
  it('says only whether a code waits for the caller, never for somebody else', async () => {
    const member = await account(), other = await account();
    const ask = async (who: { token: string }) => (await (await fetch(`${url}/person-invitations/mine`, { headers: { authorization: `Bearer ${who.token}` } })).json());
    expect(await ask(member)).toEqual({ waiting: false });
    const invitation = await issue(member);
    expect(await ask(member)).toEqual({ waiting: true });
    expect(await ask(other)).toEqual({ waiting: false });
    await service.redeem(member, { token: invitation.token });
    expect(await ask(member)).toEqual({ waiting: false });
  });

  it('rejects a wrong verified recipient without consuming the invitation', async () => {
    const intended = await account(), wrong = await account(), invitation = await issue(intended);
    await expect(service.redeem(wrong, { token: invitation.token })).rejects.toMatchObject({ status: 403 });
    expect((await db.query('SELECT consumed_at FROM person_link_invitations WHERE id=$1', [invitation.id])).rows[0].consumed_at).toBeNull();
    expect((await service.redeem(intended, { token: invitation.token })).alreadyRedeemed).toBe(false);
  });
  it('supports verified phone binding and refuses unverified phone ownership', async () => {
    const member = await account();
    const invitation = await service.issue(issuer, { creationKey: randomUUID(), personId: await person(), recipient: { channel: 'PHONE', value: member.phone }, reason: 'Fictional phone-bound review' });
    await db.query('UPDATE user_accounts SET is_phone_verified=false WHERE id=$1', [member.id]);
    await expect(service.redeem(member, { token: invitation.token })).rejects.toMatchObject({ status: 403 });
    await db.query('UPDATE user_accounts SET is_phone_verified=true WHERE id=$1', [member.id]);
    expect((await service.redeem(member, { token: invitation.token })).status).toBe('LINKED');
  });
  it('serializes simultaneous same-account redemptions and competing invitations without double ownership', async () => {
    const member = await account(), invitation = await issue(member);
    const results = await Promise.all([service.redeem(member, { token: invitation.token }), service.redeem(member, { token: invitation.token })]);
    expect(results.map(r => r.alreadyRedeemed).sort()).toEqual([false, true]);
    const a = await account(), b = await account(), target = await person();
    const first = await issue(a, target), second = await issue(b, target);
    const competed = await Promise.allSettled([service.redeem(a, { token: first.token }), service.redeem(b, { token: second.token })]);
    expect(competed.filter(r => r.status === 'fulfilled')).toHaveLength(1);
    const denied = competed.find(r => r.status === 'rejected') as PromiseRejectedResult;
    expect(denied.reason.status).toBe(409);
    expect((await db.query('SELECT count(*)::int AS n FROM user_accounts WHERE person_id=$1', [target])).rows[0].n).toBe(1);
  });
  it('rejects revoked and expired tokens and cannot use revoke to undo a consumed identity', async () => {
    const member = await account(), revoked = await issue(member);
    await service.revoke(issuer, revoked.id, { reason: 'Fictional withdrawal' });
    await expect(service.redeem(member, { token: revoked.token })).rejects.toMatchObject({ status: 409 });
    const expired = await issue(member);
    await db.query("UPDATE person_link_invitations SET created_at=NOW()-INTERVAL '2 hours',expires_at=NOW()-INTERVAL '1 hour' WHERE id=$1", [expired.id]);
    await expect(service.redeem(member, { token: expired.token })).rejects.toMatchObject({ status: 409 });
    const used = await issue(member); await service.redeem(member, { token: used.token });
    await expect(service.revoke(issuer, used.id, { reason: 'Must not unlink' })).rejects.toMatchObject({ status: 409 });
    expect((await db.query('SELECT person_id FROM user_accounts WHERE id=$1', [member.id])).rows[0].person_id).toBe(used.personId);
  });
  it('enforces current branch authority, self-review denial and issuer authority revocation', async () => {
    const member = await account(), target = await person();
    await expect(issue(member, target, outsider)).rejects.toMatchObject({ status: 403 });
    await expect(issue(issuer, target)).rejects.toMatchObject({ status: 403 });
    const temporary = await account(Role.BRANCH_VERIFIER, branchA), invitation = await issue(member, target, temporary);
    await db.query('DELETE FROM user_roles WHERE user_id=$1', [temporary.id]);
    await expect(service.redeem(member, { token: invitation.token })).rejects.toMatchObject({ status: 403 });
  });
  it('reuses immediate-family recusal and excludes pending claims, archived records and incomplete personal profiles', async () => {
    const familyIssuer = await account(Role.BRANCH_VERIFIER, branchA), target = await person(), issuerPerson = await person();
    await db.query('UPDATE user_accounts SET person_id=$1 WHERE id=$2', [issuerPerson, familyIssuer.id]);
    await db.query("INSERT INTO parent_links(parent_id,child_id,parent_type) VALUES($1,$2,'BIOLOGICAL_FATHER')", [issuerPerson, target]);
    const member = await account();
    await expect(issue(member, target, familyIssuer)).rejects.toMatchObject({ status: 403 });
    const conflict = await person();
    await db.query("INSERT INTO profile_claims(target_person_id,claimant_user_id,status,relationship_description) VALUES($1,$2,'PENDING_TIER1','Fictional competing claim')", [conflict, member.id]);
    await expect(issue(member, conflict)).rejects.toMatchObject({ status: 409 });
    const incomplete = await account(Role.REGISTERED_USER, null, false), invitation = await issue(incomplete);
    await expect(service.redeem(incomplete, { token: invitation.token })).rejects.toMatchObject({ status: 409 });
    const staleMember = await account(), stale = await issue(staleMember);
    await db.query('UPDATE persons SET is_archived=true WHERE id=$1', [stale.personId]);
    await expect(service.redeem(staleMember, { token: stale.token })).rejects.toMatchObject({ status: 409 });
  });
  it('rolls back link, membership and consumption if durable audit fails', async () => {
    const member = await account(), invitation = await issue(member);
    const spy = jest.spyOn(app.get(AuditOutboxRepository), 'recordAuditIntent').mockRejectedValueOnce(new Error('Fictional audit outage'));
    try { await expect(service.redeem(member, { token: invitation.token })).rejects.toThrow('Fictional audit outage'); } finally { spy.mockRestore(); }
    expect((await db.query('SELECT person_id FROM user_accounts WHERE id=$1', [member.id])).rows[0].person_id).toBeNull();
    expect((await db.query('SELECT claimed_user_id FROM persons WHERE id=$1', [invitation.personId])).rows[0].claimed_user_id).toBeNull();
    expect((await db.query('SELECT consumed_at FROM person_link_invitations WHERE id=$1', [invitation.id])).rows[0].consumed_at).toBeNull();
    expect((await db.query("SELECT count(*)::int AS n FROM user_roles WHERE user_id=$1 AND role='VERIFIED_MEMBER'", [member.id])).rows[0].n).toBe(0);
  });
  it('guards authenticated HTTP endpoints and applies private no-store to bearer responses', async () => {
    const member = await account(), target = await person();
    const payload = { creationKey: randomUUID(), personId: target, recipient: { channel: 'EMAIL', value: member.email }, reason: 'Fictional HTTP invitation' };
    const post = (path: string, body: any, token?: string) => fetch(url + path, { method: 'POST', headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: JSON.stringify(body) });
    expect((await post('/person-invitations', payload)).status).toBe(401);
    expect((await post('/person-invitations', payload, member.token)).status).toBe(403);
    const issued = await post('/person-invitations', payload, issuer.token);
    expect(issued.status).toBe(201); expect(issued.headers.get('cache-control')).toBe('private, no-store');
    const receipt = await issued.json() as any;
    const list = (token: string) => fetch(`${url}/person-invitations/person/${target}`, { headers: { Authorization: `Bearer ${token}` } });
    expect((await list(member.token)).status).toBe(403);
    const ownPending = await list(issuer.token);
    expect(ownPending.headers.get('cache-control')).toBe('private, no-store');
    expect(await ownPending.json()).toEqual([{
      id: receipt.id, status: 'PENDING', expiresAt: receipt.expiresAt, alreadyIssued: true, tokenRecovery: 'REVOKE_AND_REISSUE',
    }]);
    expect((await post('/person-invitations/redeem', { token: receipt.token, personId: randomUUID() }, member.token)).status).toBe(400);
    const redeemed = await post('/person-invitations/redeem', { token: receipt.token }, member.token);
    expect(redeemed.status).toBe(201); expect(redeemed.headers.get('cache-control')).toBe('private, no-store');
    expect((await redeemed.json() as any).status).toBe('LINKED');
    expect(await (await list(issuer.token)).json()).toEqual([]);
  });
});
