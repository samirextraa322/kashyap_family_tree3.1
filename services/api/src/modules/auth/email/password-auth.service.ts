import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  HttpException,
  HttpStatus,
  Injectable,
  ServiceUnavailableException,
  UnauthorizedException,
} from '@nestjs/common';
import { randomUUID } from 'crypto';
import { DatabaseService } from '../../../database/database.service';
import { AuditOutboxRepository } from '../../../database/repositories/audit-outbox.repository';
import { UserRepository } from '../../../database/repositories/user.repository';
import { RedisService } from '../../../redis/redis.service';
import { AuthService } from '../auth.service';
import { AuthenticatedUser } from '../decorators/current-user.decorator';
import { EmailAuthService, normalizeEmail } from './email-auth.service';
import { PasswordLoginDto, SetEmailPasswordDto } from './email.dto';
import {
  DUMMY_PASSWORD_HASH,
  hashPassword,
  validateNewPassword,
  verifyPassword,
} from './password.crypto';

const THROTTLE_WINDOW_SECONDS = 900;
const MAX_ATTEMPTS = 10;
const INVALID_CREDENTIALS = 'Email or password is incorrect';

export class PasswordRateLimitException extends HttpException {
  constructor(public readonly retryAfterSeconds: number) {
    super('Too many attempts. Try again later.', HttpStatus.TOO_MANY_REQUESTS);
  }
}

interface LoginIdentityRow {
  user_id: string;
  password_hash: string | null;
  is_active: boolean;
  is_suspended: boolean;
  deleted_at: Date | null;
}

interface IdentityPasswordRow {
  email: string;
  password_hash: string | null;
}

interface AccountLockRow {
  id: string;
  is_active: boolean;
  is_suspended: boolean;
  deleted_at: Date | null;
}

interface SessionLockRow {
  id: string;
  session_family_id: string;
  revoked_at: Date | null;
  expires_at: Date;
}

@Injectable()
export class PasswordAuthService {
  constructor(
    private readonly redis: RedisService,
    private readonly db: DatabaseService,
    private readonly users: UserRepository,
    private readonly audit: AuditOutboxRepository,
    private readonly auth: AuthService,
    private readonly emailAuth: EmailAuthService,
  ) {}

  private throttleKey(email: string): string {
    return 'email:pw:attempts:' + this.emailAuth.digest('password:' + email);
  }

  /** Changing the password counts on its own, so strangers trying to sign in cannot block the signed-in owner. */
  private changeKey(accountId: string): string {
    return 'email:pw:change:' + this.emailAuth.digest('password-change:' + accountId);
  }

  private async consumeAttempt(key: string): Promise<void> {
    if (!this.redis.isReady()) {
      throw new ServiceUnavailableException('Password authentication is unavailable');
    }
    const raw = (await this.redis.eval(
      `
      local count = redis.call('INCR', KEYS[1])
      local ttl = redis.call('TTL', KEYS[1])
      if count == 1 or ttl < 0 then
        redis.call('EXPIRE', KEYS[1], ARGV[1])
        ttl = tonumber(ARGV[1])
      end
      return {count, ttl}
      `,
      1,
      key,
      THROTTLE_WINDOW_SECONDS,
    )) as [number, number];
    const count = Number(raw[0]);
    const ttl = Number(raw[1]);
    if (count > MAX_ATTEMPTS) {
      throw new PasswordRateLimitException(Math.max(1, ttl > 0 ? ttl : THROTTLE_WINDOW_SECONDS));
    }
  }

  async login(dto: PasswordLoginDto, ip: string, agent: string) {
    if (!this.redis.isReady()) {
      throw new ServiceUnavailableException('Password authentication is unavailable');
    }
    const email = normalizeEmail(dto.email);
    await this.consumeAttempt(this.throttleKey(email));

    const identityRes = await this.db.query<LoginIdentityRow>(
      `SELECT e.user_id, e.password_hash, a.is_active, a.is_suspended, a.deleted_at
         FROM account_email_identities e
         JOIN user_accounts a ON a.id = e.user_id
        WHERE e.email = $1`,
      [email],
    );
    const row = identityRes.rows[0] ?? null;
    const storedHash = row?.password_hash ?? null;

    // Two read lanes at most, including the invite query. Every rejection uses
    // the same reads and barriers; an unknown identity uses a non-account UUID.
    const userId = row?.user_id ?? '00000000-0000-0000-0000-000000000000';
    const [passwordOk, user, preparation] = await Promise.all([
      verifyPassword(dto.password, storedHash ?? DUMMY_PASSWORD_HASH),
      this.users.findById(userId),
      (async () => {
        const invited = await this.emailAuth.isDestinationAllowed(email);
        const reads = await this.auth.preparePasswordSession(userId);
        return { invited, reads };
      })(),
    ]);
    const { invited, reads } = preparation;
    const accountUsable = Boolean(row && row.is_active && !row.is_suspended && !row.deleted_at);
    const operationId = randomUUID();

    if (!row || !storedHash || !passwordOk || !accountUsable || !invited) {
      await this.audit.recordAuditIntent({
        action: 'PASSWORD_LOGIN_REJECTED',
        entityType: 'user_accounts',
        entityId: operationId,
        ipAddress: ip,
      });
      throw new UnauthorizedException(INVALID_CREDENTIALS);
    }

    if (!user || !user.is_active || user.is_suspended || user.deleted_at) {
      await this.audit.recordAuditIntent({
        action: 'PASSWORD_LOGIN_REJECTED',
        entityType: 'user_accounts',
        entityId: operationId,
        ipAddress: ip,
      });
      throw new UnauthorizedException(INVALID_CREDENTIALS);
    }

    await this.redis.del(this.throttleKey(email));
    try {
      return await this.auth.createVerifiedSession(
        user,
        { otpSessionId: operationId, code: '', deviceInfo: dto.deviceInfo },
        ip, agent, operationId, undefined, { ...reads, passwordHash: storedHash },
      );
    } catch (error) {
      if (error instanceof UnauthorizedException) {
        await this.audit.recordAuditIntent({
          action: 'PASSWORD_LOGIN_REJECTED', entityType: 'user_accounts', entityId: operationId,
          ipAddress: ip,
        });
        throw new UnauthorizedException(INVALID_CREDENTIALS);
      }
      throw error;
    }
  }

  async status(owner: AuthenticatedUser): Promise<{ available: boolean; set: boolean }> {
    const res = await this.db.query<{ password_hash: string | null }>(
      'SELECT password_hash FROM account_email_identities WHERE user_id = $1',
      [owner.id],
    );
    const row = res.rows[0];
    return {
      available: Boolean(row),
      set: Boolean(row?.password_hash),
    };
  }

  async setPassword(
    owner: AuthenticatedUser,
    dto: SetEmailPasswordDto,
    ip: string,
  ): Promise<{ set: true }> {
    const existingRes = await this.db.query<IdentityPasswordRow>(
      'SELECT email, password_hash FROM account_email_identities WHERE user_id = $1',
      [owner.id],
    );
    const existing = existingRes.rows[0];
    if (!existing) {
      throw new ConflictException('Link an email before setting a password');
    }

    const isFresh = await this.emailAuth.isFreshOwner(owner);
    if (!isFresh) {
      if (!dto.currentPassword || !existing.password_hash) {
        throw new ForbiddenException('Sign in again or enter your current password');
      }
      await this.consumeAttempt(this.changeKey(owner.id));
      const currentOk = await verifyPassword(dto.currentPassword, existing.password_hash);
      if (!currentOk) {
        throw new ForbiddenException('Current password is incorrect');
      }
      await this.redis.del(this.changeKey(owner.id));
    }

    const validation = validateNewPassword(dto.password, existing.email);
    if (!validation.ok) {
      throw new BadRequestException(validation.message);
    }

    // Hash before opening the transaction so row locks are not held during scrypt.
    const newHash = await hashPassword(dto.password);

    await this.db.transaction(async (tx) => {
      const accountRes = await tx.query<AccountLockRow>(
        'SELECT id, is_active, is_suspended, deleted_at FROM user_accounts WHERE id = $1 FOR UPDATE',
        [owner.id],
      );
      const account = accountRes.rows[0];
      if (!account || !account.is_active || account.is_suspended || account.deleted_at) {
        throw new ForbiddenException('Account unavailable');
      }

      const identityRes = await tx.query<IdentityPasswordRow>(
        'SELECT email, password_hash FROM account_email_identities WHERE user_id = $1 FOR UPDATE',
        [owner.id],
      );
      const identity = identityRes.rows[0];
      if (!identity) {
        throw new ConflictException('Link an email before setting a password');
      }

      const hadPassword = Boolean(identity.password_hash);

      if (hadPassword) {
        // Follow the lock order from session-management.service.ts:
        // advisory locks on sorted session_family_ids, then user_sessions ORDER BY id FOR UPDATE.
        const identitiesRes = await tx.query<{ id: string; session_family_id: string }>(
          `SELECT id, session_family_id
             FROM user_sessions
            WHERE user_id = $1 AND (id = $2 OR revoked_at IS NULL)`,
          [owner.id, owner.sessionId],
        );
        const families = [...new Set(identitiesRes.rows.map((r) => r.session_family_id))].sort();
        for (const family of families) {
          await tx.query('SELECT pg_advisory_xact_lock(hashtextextended($1, 0))', [
            'session-family:' + family,
          ]);
        }
        const sessionRows = (
          await tx.query<SessionLockRow>(
            `SELECT id, session_family_id, revoked_at, expires_at
               FROM user_sessions
              WHERE user_id = $1 AND (id = $2 OR revoked_at IS NULL)
              ORDER BY id
              FOR UPDATE`,
            [owner.id, owner.sessionId],
          )
        ).rows;
        const caller = sessionRows.find((r) => r.id === owner.sessionId);
        const nowRes = await tx.query<{ now: Date }>('SELECT CURRENT_TIMESTAMP AS now');
        const now = new Date(nowRes.rows[0].now).getTime();
        if (!caller || caller.revoked_at || new Date(caller.expires_at).getTime() <= now) {
          throw new UnauthorizedException();
        }

        await tx.query(
          `UPDATE account_email_identities
              SET password_hash = $1, password_set_at = CURRENT_TIMESTAMP
            WHERE user_id = $2`,
          [newHash, owner.id],
        );
        await tx.query(
          `UPDATE user_sessions
              SET revoked_at = COALESCE(revoked_at, CURRENT_TIMESTAMP),
                  owner_revoked_at = COALESCE(owner_revoked_at, CURRENT_TIMESTAMP)
            WHERE user_id = $1
              AND session_family_id <> $2
              AND (revoked_at IS NULL OR owner_revoked_at IS NULL)`,
          [owner.id, caller.session_family_id],
        );
      } else {
        await tx.query(
          `UPDATE account_email_identities
              SET password_hash = $1, password_set_at = CURRENT_TIMESTAMP
            WHERE user_id = $2`,
          [newHash, owner.id],
        );
      }

      await this.audit.recordAuditIntent(
        {
          action: hadPassword ? 'PASSWORD_CHANGED' : 'PASSWORD_SET',
          entityType: 'user_accounts',
          entityId: owner.id,
          actorId: owner.id,
          ipAddress: ip,
        },
        tx,
      );
    });

    return { set: true };
  }
}
