import { registerDrainJob, isDraining } from '../platform/runtime/drain';
import { Inject, Injectable, Logger, OnApplicationBootstrap, OnModuleDestroy } from '@nestjs/common';
import { createHash } from 'crypto';
import { existsSync, readFileSync } from 'fs';
import { resolve } from 'path';
import { PoolClient } from 'pg';
import { APP_CONFIG, AppConfig } from '../platform/config/app-config';
import { runsBackgroundJobs } from '../platform/runtime/process-role';
import { DatabaseService } from './database.service';

// A closed manifest, never a caller-supplied path or arbitrary directory listing.
const FILES = ['171_family_notices.sql', '171_family_notices_indexes.sql', '173_family_picture_indexes.sql'] as const;
const LOCK = 2027010174;
export function severalBackfillFiles() {
  // Both src/database and dist/database live two levels below services/api.
  // Docker has dist/database two levels below /app instead.
  const folder = resolve(__dirname, '../../database/backfills');
  const sourceFolder = resolve(__dirname, '../../../../database/backfills');
  const fixedFolder = [folder, sourceFolder, resolve(process.cwd(), 'database/backfills')].find(candidate => existsSync(candidate));
  if (!fixedFolder || FILES.some(name => !existsSync(resolve(fixedFolder, name)))) throw new Error('SEVERAL_BACKFILL_MISSING_SQL');
  return FILES.map(name => {
    const sql = readFileSync(resolve(fixedFolder, name), 'utf8');
    return { name, hash: createHash('sha256').update(sql).digest('hex'),
      statements: sql.replace(/--[^\n]*/g, '').split(';').map(s => s.trim()).filter(s => Boolean(s) && !/^(SET|RESET)\b/i.test(s)) };
  });
}

@Injectable()
export class SeveralBackfillService implements OnApplicationBootstrap, OnModuleDestroy {
  private readonly logger = new Logger(SeveralBackfillService.name);
  private timer?: NodeJS.Timeout;
  private running?: Promise<void>;
  private stopped = false;
  private failures = 0;
  private workAfter = 0;
  constructor(private readonly db: DatabaseService, @Inject(APP_CONFIG) private readonly config: AppConfig) {}

  onApplicationBootstrap(): void {
    registerDrainJob(this);
    if (this.config.severalFamilies.enabled) this.logger.warn('FAMILY_SEVERAL_ENABLED held off until background backfills are complete');
    if (this.db.getIsMemoryDb()) return;
    // Readiness polling also runs on API-only processes. No startup await and no request-path SQL.
    this.workAfter = Date.now() + 60_000 + Math.random() * 120_000;
    this.schedule(5_000);
  }

  private schedule(delay: number): void {
    if (this.stopped || isDraining()) return;
    this.timer = setTimeout(() => {
      this.running = this.tick().then(ready => {
        this.failures = 0;
        const idle = ready || Date.now() < this.workAfter;
        this.schedule(idle ? 10_000 : 1_000 + Math.random() * 1_000);
      }).catch((error: unknown) => {
        this.setReady(false);
        // Never echo SQL errors, statements, parameters, stacks, or server details.
        this.logger.warn(error instanceof Error && error.message === 'SEVERAL_BACKFILL_MISSING_SQL'
          ? 'SEVERAL_BACKFILL_MISSING_SQL: shipped SQL folder or file is missing'
          : 'SEVERAL_BACKFILL_RETRY: background preparation incomplete');
        this.schedule(Math.min(300_000, 30_000 * 2 ** Math.min(++this.failures, 7) + Math.random() * 30_000));
      });
    }, delay);
    this.timer.unref();
  }

  async onModuleDestroy(): Promise<void> {
    this.stopped = true;
    if (this.timer) clearTimeout(this.timer);
    await this.running;
  }

  private setReady(ready: boolean): void {
    if (ready && !this.config.severalFamilies.backfillsReady && this.config.severalFamilies.enabled)
      this.logger.log('SEVERAL_BACKFILL_READY: family switch gate opened');
    this.config.severalFamilies.backfillsReady = ready;
  }

  private async limits(client: PoolClient, batch = false): Promise<void> {
    await client.query("SET lock_timeout = '2s'");
    await client.query(batch ? "SET statement_timeout = '5s'" : "SET statement_timeout = '30s'");
  }

  /** One short autocommit turn: at most two batches or one DDL step. */
  async tick(): Promise<boolean> {
    let client: PoolClient | undefined;
    let holdsLock = false;
    let broken = false;
    try {
      const files = severalBackfillFiles();
      client = await this.db.getClient();
      await this.limits(client);
      const complete = await client.query<{ name: string; content_hash: string; next_statement: number; completed_at: string | null }>(
        'SELECT name, content_hash, next_statement, completed_at FROM background_backfill_files');
      const pending = files.filter(f => !complete.rows.some(r => r.name === f.name && r.content_hash === f.hash && r.completed_at));
      this.setReady(pending.length === 0);
      if (!pending.length) return true;
      if (!runsBackgroundJobs({ ROLE: this.config.role }) || this.stopped || Date.now() < this.workAfter) return false;
      holdsLock = (await client.query<{ locked: boolean }>('SELECT pg_try_advisory_lock($1) AS locked', [LOCK])).rows[0].locked;
      if (!holdsLock) return false;
      const file = pending[0];
      const progress = await client.query<{ next_statement: number; completed_at: string | null }>(
        'SELECT next_statement, completed_at FROM background_backfill_files WHERE name=$1 AND content_hash=$2', [file.name, file.hash]);
      if (progress.rows[0]?.completed_at) return false;
      const position = progress.rows[0]?.next_statement ?? 0;
      const statement = file.statements[position];
      if (!statement) throw new Error('Invalid backfill progress');
      const index = /^CREATE INDEX CONCURRENTLY IF NOT EXISTS ([a-z_]+)/.exec(statement)?.[1];
      if (index && await this.repairIndex(client, index)) return false;
      const batch = /^WITH\b/.test(statement);
      await this.limits(client, batch);
      const result = await client.query(statement);
      if (batch && (result.rowCount ?? 0) > 0) return false;
      if (batch) {
        // A cheap existence check avoids repeating an empty update scan. Locked rows
        // remain visible here, so SKIP LOCKED cannot falsely complete a statement.
        const source = statement.slice(statement.indexOf('(') + 1, statement.indexOf(')\nUPDATE'))
          .replace(/ORDER BY[\s\S]*$/i, '');
        await this.limits(client, true);
        const left = await client.query<{ remaining: boolean }>(`SELECT EXISTS (${source}) AS remaining`);
        if (left.rows[0]?.remaining) {
          await this.limits(client, true);
          await client.query(statement.replace(/ SKIP LOCKED/g, ''));
          return false;
        }
      }
      await this.limits(client);
      await client.query(`INSERT INTO background_backfill_files(name,content_hash,next_statement,completed_at) VALUES($1,$2,$3,CASE WHEN $4 THEN now() ELSE NULL END)
        ON CONFLICT(name) DO UPDATE SET content_hash=EXCLUDED.content_hash, next_statement=EXCLUDED.next_statement, completed_at=EXCLUDED.completed_at`,
        [file.name, file.hash, position + 1, position + 1 === file.statements.length]);
      return false;
    } catch (error) {
      broken = true;
      this.setReady(false);
      throw error;
    } finally {
      if (client) {
        try {
          await this.limits(client);
          if (holdsLock) await client.query('SELECT pg_advisory_unlock($1)', [LOCK]);
          await client.query('RESET lock_timeout');
          await client.query('RESET statement_timeout');
        } catch { broken = true; }
        client.release(broken || undefined);
      }
    }
  }

  private async repairIndex(client: PoolClient, name: string): Promise<boolean> {
    const result = await client.query<{ indisvalid: boolean }>(
      'SELECT i.indisvalid FROM pg_index i WHERE i.indexrelid=to_regclass($1)', [name]);
    if (result.rows[0]?.indisvalid === false) {
      // Identifier comes only from the closed, shipped manifest; never from the database or input.
      if (!/^[a-z_]+$/.test(name)) throw new Error('Invalid manifest index');
      await this.limits(client);
      await client.query(`DROP INDEX CONCURRENTLY IF EXISTS "${name}"`);
      return true;
    }
    return false;
  }
}
