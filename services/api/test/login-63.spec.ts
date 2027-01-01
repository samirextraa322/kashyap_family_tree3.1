import 'reflect-metadata';
import { JwtService } from '@nestjs/jwt';
import { Role } from '@kashyap/contracts';
import { ServiceUnavailableException, UnauthorizedException } from '@nestjs/common';
import { AuthService } from '../src/modules/auth/auth.service';
import type { UserAccountRecord } from '../src/database/repositories/user.repository';
import type { PoolClient } from 'pg';

const user = {
  id: '63000000-0000-4000-8000-000000000001', phone_number: null,
  is_active: true, is_suspended: false, deleted_at: null, person_id: null, is_phone_verified: false,
} as UserAccountRecord;
const reads = { roles: [{ role: Role.REGISTERED_USER, branch_id: null }], passwordHash: 'fictional-hash' };

describe('LOGIN-63 shared session issuer', () => {
  function harness() {
    let suspended = false, changed = false, auditFailure = false;
    const committed: string[] = [];
    const statements: string[] = [];
    const tx = { query: jest.fn(async (sql: string) => {
      statements.push(sql);
      if (!sql.includes('WITH locked')) throw new Error('Unexpected session statement');
      if (auditFailure) throw new Error('Fictional audit insertion failure');
      if (suspended || changed) return { rows: [] };
      return { rows: [{ id: '63000000-0000-4000-8000-000000000002', deletion_cancelled: false }] };
    }) };
    const db = { transaction: jest.fn(async (run: (client: PoolClient) => Promise<unknown>) => {
      statements.push('BEGIN');
      try {
        const result = await run(tx as unknown as PoolClient);
        statements.push('COMMIT');
        committed.push('session', 'LOGIN', 'PASSWORD_LOGIN_SUCCEEDED');
        return result;
      } catch (error) { statements.push('ROLLBACK'); throw error; }
    }) };
    const users = { getUserRoles: jest.fn().mockResolvedValue(reads.roles) };
    const sessions = { createSession: jest.fn().mockResolvedValue({ id: 'old-session' }) };
    const outbox = { recordAuditIntent: jest.fn().mockResolvedValue({ id: 'intent' }), processOutboxEntry: jest.fn() };
    const auth = new AuthService(
      new JwtService({ secret: 'fictional-unit-secret' }),
      {} as ConstructorParameters<typeof AuthService>[1],
      users as unknown as ConstructorParameters<typeof AuthService>[2],
      sessions as unknown as ConstructorParameters<typeof AuthService>[3],
      {} as ConstructorParameters<typeof AuthService>[4],
      {} as ConstructorParameters<typeof AuthService>[5],
      {} as ConstructorParameters<typeof AuthService>[6],
      db as unknown as ConstructorParameters<typeof AuthService>[7],
      outbox as unknown as ConstructorParameters<typeof AuthService>[8],
    );
    const login = (): ReturnType<AuthService['createVerifiedSession']> => Reflect.apply(auth.createVerifiedSession, auth, [
      user, { otpSessionId: 'fictional-operation', code: '' },
      '127.0.0.1', 'fictional-agent', 'fictional-operation', undefined, reads,
    ]);
    return { login, committed, statements, tx, outbox,
      suspend: () => { suspended = true; }, change: () => { changed = true; }, failAudit: () => { auditFailure = true; } };
  }

  it.each(['suspended', 'password changed'])('LOGIN-63 rechecks an account %s after preparation', async state => {
    const h = harness();
    if (state === 'suspended') h.suspend(); else h.change();
    await expect(h.login()).rejects.toThrow(UnauthorizedException);
    expect(h.committed).toEqual([]);
    expect(h.statements.at(-1)).toBe('ROLLBACK');
  });

  it('LOGIN-63 audit failure rolls back the session and never returns credentials', async () => {
    const h = harness(); h.failAudit();
    await expect(h.login()).rejects.toThrow(ServiceUnavailableException);
    expect(h.statements).toHaveLength(3);
    expect(h.statements[1]).toContain('PASSWORD_LOGIN_SUCCEEDED');
    expect(h.committed).toEqual([]);
    expect(h.statements.at(-1)).toBe('ROLLBACK');
  });

  it('LOGIN-63 issues two independent sign-ins with one write statement each', async () => {
    const h = harness();
    const result = await Promise.all([h.login(), h.login()]);
    expect(result[0].refreshToken).not.toBe(result[1].refreshToken);
    expect(result.map(r => r.user.roles)).toEqual([[Role.REGISTERED_USER], [Role.REGISTERED_USER]]);
    expect(h.tx.query).toHaveBeenCalledTimes(2);
    expect(h.committed).toEqual(['session', 'LOGIN', 'PASSWORD_LOGIN_SUCCEEDED', 'session', 'LOGIN', 'PASSWORD_LOGIN_SUCCEEDED']);
    expect(h.outbox.processOutboxEntry).not.toHaveBeenCalled();
  });

  it('LOGIN-63 uses BEGIN, a locked CTE with both success intents, and COMMIT', async () => {
    const h = harness(); await h.login();
    expect(h.statements).toHaveLength(3);
    expect(h.statements[0]).toBe('BEGIN');
    expect(h.statements[1]).toContain('FOR UPDATE');
    expect(h.statements[1]).toContain('PASSWORD_LOGIN_SUCCEEDED');
    expect(h.statements[2]).toBe('COMMIT');
  });
});
