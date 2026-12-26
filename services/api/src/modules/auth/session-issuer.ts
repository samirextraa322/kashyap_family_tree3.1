import type { PoolClient } from 'pg';
import type { AuthSessionDto, VerifyOtpDto } from '@kashyap/contracts';
import type { UserAccountRecord } from '../../database/repositories/user.repository';

/**
 * The one way another module signs somebody in: the same sessions, device record, audit entry and tokens as
 * every other sign-in. Provided by AuthService.
 */
export abstract class SessionIssuer {
  abstract createVerifiedSession(
    user: UserAccountRecord, dto: VerifyOtpDto, clientIp: string, userAgent: string, operationId: string, within?: PoolClient,
  ): Promise<AuthSessionDto>;
}
