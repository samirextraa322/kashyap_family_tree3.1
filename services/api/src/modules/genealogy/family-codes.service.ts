import {
  ConflictException,
  ForbiddenException,
  HttpException,
  HttpStatus,
  Inject,
  Injectable,
  NotFoundException,
  ServiceUnavailableException,
} from '@nestjs/common';
import type { PoolClient } from 'pg';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { APP_CONFIG, AppConfig } from '../../platform/config/app-config';
import { RedisService } from '../../redis/redis.service';
import { AuthenticatedUser, member } from '../auth';
import { MinorPolicyService, minorNotAllowed } from '../profile';
import {
  FAMILY_CODE_HASH_KEY_MIN_LENGTH,
  FAMILY_CODE_MAX_LIVE,
  FAMILY_CODE_MAX_PER_DAY,
  FAMILY_CODE_MAX_WRONG_TRIES,
  FAMILY_CODE_TRY_WINDOW_SECONDS,
  familyCodeDigest,
  formatFamilyCode,
  generateFamilyCode,
  normalizeFamilyCode,
} from './family-code.policy';
import { nptDayWindow } from './family-suggestions.service';

export class FamilyCodeRateLimitException extends HttpException {
  constructor(errorCode: string, readonly retryAfterSeconds: number) {
    super({ statusCode: HttpStatus.TOO_MANY_REQUESTS, errorCode, message: 'Too many attempts. Please try again later.' },
      HttpStatus.TOO_MANY_REQUESTS);
  }
}

/** One answer for unknown, wrong, expired, cancelled, used-up and no-longer-valid codes. */
const invalidCode = () =>
  new NotFoundException({ errorCode: 'FAMILY_CODE_INVALID', message: 'This family code does not work' });

export interface FamilyCodeDto {
  id: string;
  createdAt: string;
  expiresAt: string;
  useCount: number;
}

interface CodeRow {
  id: string;
  created_at: Date;
  expires_at: Date;
  use_count: number;
}

const toDto = (row: CodeRow): FamilyCodeDto => ({
  id: row.id,
  createdAt: new Date(row.created_at).toISOString(),
  expiresAt: new Date(row.expires_at).toISOString(),
  useCount: row.use_count,
});

/** JOIN-CODE: family codes a linked adult member sends to a relative who is not yet in the tree, or in a tree not yet joined. */
@Injectable()
export class FamilyCodesService {
  constructor(
    private readonly db: DatabaseService,
    private readonly audit: AuditOutboxRepository,
    private readonly redis: RedisService,
    private readonly minorPolicy: MinorPolicyService,
    @Inject(APP_CONFIG) private readonly config: AppConfig,
  ) {}

  private hashKey(): string {
    const key = this.config.auth.accessInvites.hashKey.trim();
    if (key.length < FAMILY_CODE_HASH_KEY_MIN_LENGTH) throw new ServiceUnavailableException('Family codes are unavailable');
    return key;
  }

  /** The new code is returned once and cannot be read again. */
  async create(actor: AuthenticatedUser): Promise<FamilyCodeDto & { code: string }> {
    member(actor);
    const hashKey = this.hashKey();
    return this.db.transaction(async (tx) => {
      const personId = await this.issuerPersonId(tx, actor.id);
      await tx.query("SELECT pg_advisory_xact_lock(hashtextextended('family-code:person:' || $1, 0))", [personId]);
      const { start, nextStart } = nptDayWindow();
      const counts = (await tx.query<{ live: number; today: number }>(
        `SELECT count(*) FILTER (WHERE revoked_at IS NULL AND expires_at > CURRENT_TIMESTAMP)::int AS live,
                count(*) FILTER (WHERE created_at >= $2)::int AS today
           FROM family_codes WHERE issuer_person_id = $1`,
        [personId, start],
      )).rows[0];
      if (counts.live >= FAMILY_CODE_MAX_LIVE) {
        throw new ConflictException({ errorCode: 'FAMILY_CODE_LIMIT', message: 'Cancel an old code before making a new one' });
      }
      if (counts.today >= FAMILY_CODE_MAX_PER_DAY) {
        throw new FamilyCodeRateLimitException('FAMILY_CODE_DAILY_LIMIT', Math.max(1, Math.ceil((nextStart.getTime() - Date.now()) / 1000)));
      }

      const code = generateFamilyCode();
      const row = (await tx.query<CodeRow>(
        `INSERT INTO family_codes (code_hash, issuer_account_id, issuer_person_id)
         VALUES ($1, $2, $3) RETURNING id, created_at, expires_at, use_count`,
        [familyCodeDigest(code, hashKey), actor.id, personId],
      )).rows[0];
      await this.audit.recordAuditIntent(
        {
          action: 'FAMILY_CODE_CREATED',
          entityType: 'family_code',
          entityId: row.id,
          actorId: actor.id,
          newValue: { issuerPersonId: personId, expiresAt: new Date(row.expires_at).toISOString() },
        },
        tx,
      );
      return { ...toDto(row), code: formatFamilyCode(code) };
    });
  }

  /** Active, verified, linked, adult member, or nothing. */
  private async issuerPersonId(tx: PoolClient, accountId: string): Promise<string> {
    const row = (await tx.query<{ person_id: string | null; is_active: boolean; is_suspended: boolean; deleted_at: Date | null; verified: boolean }>(
      `SELECT u.person_id, u.is_active, u.is_suspended, u.deleted_at,
              (u.is_phone_verified OR EXISTS (SELECT 1 FROM account_email_identities e
                 WHERE e.user_id = u.id AND e.verified_at IS NOT NULL)) AS verified
         FROM user_accounts u WHERE u.id = $1 FOR SHARE`,
      [accountId],
    )).rows[0];
    if (!row || !row.is_active || row.is_suspended || row.deleted_at || !row.verified) {
      throw new ForbiddenException('Active verified account required');
    }
    const person = row.person_id
      ? (await tx.query<{ id: string; is_minor_protected: boolean }>(
          "SELECT id, is_minor_protected FROM persons WHERE id = $1 AND is_archived = FALSE AND living_status = 'LIVING' FOR SHARE",
          [row.person_id],
        )).rows[0]
      : undefined;
    if (!person) throw new ForbiddenException('A linked member account is required to make a family code');
    if (person.is_minor_protected || (await this.minorPolicy.isKnownMinor(accountId, tx))) throw minorNotAllowed();
    return person.id;
  }

  /** The caller's codes that are neither cancelled nor expired. No code text and no names. */
  async mine(actor: AuthenticatedUser): Promise<{ items: FamilyCodeDto[] }> {
    const res = await this.db.query<CodeRow>(
      `SELECT c.id, c.created_at, c.expires_at, c.use_count
         FROM family_codes c
         JOIN user_accounts u ON u.id = c.issuer_account_id AND u.person_id = c.issuer_person_id
        WHERE c.issuer_account_id = $1 AND c.revoked_at IS NULL AND c.expires_at > CURRENT_TIMESTAMP
        ORDER BY c.created_at DESC, c.id`,
      [actor.id],
    );
    return { items: res.rows.map(toDto) };
  }

  /** Cancelling also ends what relatives who already redeemed the code could look up. */
  async revoke(actor: AuthenticatedUser, codeId: string): Promise<{ id: string; revoked: true }> {
    const id = uuid(codeId, 'code');
    return this.db.transaction(async (tx) => {
      const row = (await tx.query<{ revoked_at: Date | null }>(
        'SELECT revoked_at FROM family_codes WHERE id = $1 AND issuer_account_id = $2 FOR UPDATE',
        [id, actor.id],
      )).rows[0];
      if (!row) throw new NotFoundException({ errorCode: 'FAMILY_CODE_NOT_FOUND', message: 'Code not found' });
      if (!row.revoked_at) {
        await tx.query('UPDATE family_codes SET revoked_at = CURRENT_TIMESTAMP WHERE id = $1', [id]);
        await this.audit.recordAuditIntent(
          { action: 'FAMILY_CODE_REVOKED', entityType: 'family_code', entityId: id, actorId: actor.id },
          tx,
        );
      }
      return { id, revoked: true as const };
    });
  }

  async redeem(actor: AuthenticatedUser, body: unknown, ip: string): Promise<{ redeemed: true }> {
    allowedFields(body, ['code']);
    const input = (body as { code?: unknown }).code;
    if (typeof input !== 'string') throw invalidCode();
    const hashKey = this.hashKey();
    await this.activePersonId(this.db, actor.id);

    // Counted before the code is looked at, so parallel guesses cannot pass the limit; given back on success.
    const keys = [`family-code:tries:account:${actor.id}`, `family-code:tries:ip:${ip}`];
    await this.reserveTry(keys);
    const code = normalizeFamilyCode(input);
    if (!code) throw invalidCode();

    await this.db.transaction(async (tx) => {
      await tx.query("SET LOCAL lock_timeout = '5s'");
      const personId = await this.activePersonId(tx, actor.id, true);
      // The row lock keeps max_uses exact when many redeem at once.
      const row = (await tx.query<{ id: string; issuer_person_id: string; use_count: number; max_uses: number }>(
        `SELECT c.id, c.issuer_person_id, c.use_count, c.max_uses
           FROM family_codes c
           JOIN user_accounts i ON i.id = c.issuer_account_id AND i.is_active = TRUE AND i.is_suspended = FALSE
                AND i.deleted_at IS NULL AND i.person_id = c.issuer_person_id
           JOIN persons p ON p.id = c.issuer_person_id AND p.is_archived = FALSE
          WHERE c.code_hash = $1 AND c.revoked_at IS NULL AND c.expires_at > CURRENT_TIMESTAMP
          FOR UPDATE OF c`,
        [familyCodeDigest(code, hashKey)],
      )).rows[0];
      // One's own code opens nothing new.
      if (!row || row.issuer_person_id === personId) throw invalidCode();
      // Used before: an ended code cannot be reused; otherwise the time does not start again.
      const existing = (await tx.query<{ ended_at: Date | null }>(
        'SELECT ended_at FROM family_code_uses WHERE code_id = $1 AND account_id = $2 FOR UPDATE',
        [row.id, actor.id],
      )).rows[0];
      if (existing) {
        if (existing.ended_at) throw invalidCode();
        await tx.query('UPDATE family_code_uses SET account_person_id = $3 WHERE code_id = $1 AND account_id = $2',
          [row.id, actor.id, personId]);
        return;
      }
      if (row.use_count >= row.max_uses) throw invalidCode();
      await tx.query('UPDATE family_codes SET use_count = use_count + 1 WHERE id = $1', [row.id]);
      await tx.query(
        'INSERT INTO family_code_uses (code_id, account_id, issuer_person_id, account_person_id) VALUES ($1, $2, $3, $4)',
        [row.id, actor.id, row.issuer_person_id, personId],
      );
      await this.audit.recordAuditIntent(
        {
          action: 'FAMILY_CODE_REDEEMED',
          entityType: 'family_code',
          entityId: row.id,
          actorId: actor.id,
          newValue: { issuerPersonId: row.issuer_person_id },
        },
        tx,
      );
    });
    await this.releaseTry(keys);
    return { redeemed: true };
  }

  /** The Person of an active account, or null outside the tree. */
  private async activePersonId(runner: PoolClient | DatabaseService, accountId: string, lock = false): Promise<string | null> {
    const sql = `SELECT person_id, is_active, is_suspended, deleted_at FROM user_accounts WHERE id = $1${lock ? ' FOR SHARE' : ''}`;
    const row = (await (runner as PoolClient).query<{ person_id: string | null; is_active: boolean; is_suspended: boolean; deleted_at: Date | null }>(
      sql, [accountId])).rows[0];
    if (!row || !row.is_active || row.is_suspended || row.deleted_at) throw new ForbiddenException('Active account required');
    return row.person_id;
  }

  private async reserveTry(keys: string[]): Promise<void> {
    // Without Redis guesses cannot be counted, so nothing is accepted.
    if (!this.redis.isReady()) throw new ServiceUnavailableException('Family codes are unavailable');
    const [count, ttl] = (await this.redis.eval(
      `local worst, wait = 0, 0
       for _, key in ipairs(KEYS) do
         local count = redis.call('INCR', key)
         local ttl = redis.call('TTL', key)
         if ttl < 0 then redis.call('EXPIRE', key, ARGV[1]) ttl = tonumber(ARGV[1]) end
         if count > worst then worst = count end
         if count > tonumber(ARGV[2]) and ttl > wait then wait = ttl end
       end
       return {worst, wait}`,
      keys.length,
      ...keys,
      FAMILY_CODE_TRY_WINDOW_SECONDS,
      FAMILY_CODE_MAX_WRONG_TRIES,
    )) as [number, number];
    if (Number(count) > FAMILY_CODE_MAX_WRONG_TRIES) {
      throw new FamilyCodeRateLimitException('FAMILY_CODE_TRIES', Math.max(1, Number(ttl)));
    }
  }

  private async releaseTry(keys: string[]): Promise<void> {
    await this.redis.eval(
      `for _, key in ipairs(KEYS) do
         if tonumber(redis.call('GET', key) or '0') > 0 then redis.call('DECR', key) end
       end
       return 1`,
      keys.length,
      ...keys,
    ).catch(() => undefined);
  }
}
