import { Role } from '@kashyap/contracts';
import type { DatabaseService } from '../src/database/database.service';
import type { AuditRepository } from '../src/database/repositories/audit.repository';
import { MfaService } from '../src/modules/auth/mfa.service';

describe('Admin authenticator switch', () => {
  const saved = process.env;
  afterEach(() => { process.env = saved; });

  const enforce = (value?: string) => {
    process.env = { ...saved, NODE_ENV: 'production', MFA_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString('base64') };
    delete process.env.AUTH_ADMIN_MFA_ENFORCED;
    if (value !== undefined) process.env.AUTH_ADMIN_MFA_ENFORCED = value;
    const db = { query: jest.fn().mockResolvedValue({ rows: [] }) } as unknown as DatabaseService;
    return new MfaService(db, {} as AuditRepository).enforce('fictional-user', {}, [Role.SUPER_ADMIN], 'GET', '/audit/dashboard');
  };

  it.each([undefined, 'true', ''])('keeps admin MFA on when the switch is %p', async value => {
    await expect(enforce(value)).rejects.toMatchObject({ response: { errorCode: 'MFA_REQUIRED' } });
  });

  it('lets admins in without an authenticator only when it is exactly false', async () => {
    await expect(enforce('false')).resolves.toBeUndefined();
  });
});
