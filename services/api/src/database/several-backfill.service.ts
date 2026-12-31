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
  const fixedFolder = existsSync(folder) ? folder : sourceFolder;
  return FILES.map(name => {
    const sql = readFileSync(resolve(fixedFolder, name), 'utf8');
    return { name, hash: createHash('sha256').update(sql).digest('hex'),
      statements: sql.replace(/--[^\n]*/g, '').split(';').map(s => s.trim()).filter(Boolean) };
  });
}

@Injectable()
export class SeveralBackfillService implements OnApplicationBootstrap, OnModuleDestroy {
  private readonly logger = new Logger(SeveralBackfillService.name);
  private timer?: NodeJS.Timeout;
  private running?: Promise<void>;
  private stopped = false;
  private failures = 0;
  constructor(private readonly db: DatabaseService, @Inject(APP_CONFIG) private readonly config: AppConfig) {}

  onApplicationBootstrap(): void {
    if (this.config.severalFamilies.enabled) this.logger.warn('FAMILY_SEVERAL_ENABLED held off until background backfills are complete');
    if (this.db.getIsMemoryDb()) return;
    // Readiness polling also runs on API-only processes. No startup await and no request-path SQL.
    this.schedule(60_000 + Math.random() * 120_000);
  }

  private schedule(delay: number): void {
    if (this.stopped) return;
    this.timer = setTimeout(() => {
      this.running = this.tick().then(ready => {
        this.failures = 0;
        if (!ready) this.schedule(30_000 + Math.random() * 30_000);
      }).catch(() => {
        // Never echo SQL errors, statements, parameters, stacks, or server details.
        this.logger.warn('SEVERAL_BACKFILL_RETRY: background preparation incomplete');
        this.schedule(Math.min(3_600_000, 30_000 * 2 ** Math.min(++this.failures, 7)) + Math.random() * 30_000);
      });
    }, delay);
    this.timer.unref();
  }

  async onModuleDestroy(): Promise<void> {
    this.stopped = true;
    if (this.timer) clearTimeout(this.timer);
    await this.running;
  }

  async pause(): Promise<void> { await new Promise<void>(done => setTimeout(done, 250)); }

  /** One session, no BEGIN: concurrent indexes must run in autocommit.
   * Called by the serial scheduler (and directly by isolated regression tests).
   */
  async tick(): Promise<boolean> {
    const files = severalBackfillFiles();
    const client = await this.db.getClient();

    try {
      await client.query("SET lock_timeout = '2s'");
      await client.query("SET statement_timeout = '30s'");
      const complete = await client.query<{ name: string; content_hash: string }>('SELECT name, content_hash FROM background_backfill_files');
      const pending = files.filter(f => !complete.rows.some(r => r.name === f.name && r.content_hash === f.hash));
      if (pending.length === 0) { this.config.severalFamilies.backfillsReady = true; return true; }
      if (!runsBackgroundJobs({ ROLE: this.config.role }) || this.stopped) return false;
      const locked = (await client.query<{ locked: boolean }>('SELECT pg_try_advisory_lock($1) AS locked', [LOCK])).rows[0].locked;
      if (!locked) return false;
      // Recheck after the lock: another worker may have finished since our first question.
      for (const file of pending) {
        if (this.stopped) return false;
        const done = await client.query('SELECT 1 FROM background_backfill_files WHERE name=$1 AND content_hash=$2', [file.name, file.hash]);
        if (done.rows.length) continue;
        for (const statement of file.statements) {
          if (this.stopped) return false;
          const index = /^CREATE INDEX CONCURRENTLY IF NOT EXISTS ([a-z_]+)/.exec(statement)?.[1];
          if (index) await this.repairIndex(client, index);
          let updated: number;
          do {
            const result = await client.query(statement);
            updated = /^WITH\b/.test(statement) ? result.rowCount ?? 0 : 0;
            // SKIP LOCKED zero is not proof of completion: probe with bounded lock wait.
            if (/^WITH\b/.test(statement) && updated === 0) {
              const drain = await client.query(statement.replace(/ SKIP LOCKED/g, ''));
              updated = drain.rowCount ?? 0;
            }
            await this.pause();
            if (this.stopped) return false;
          } while (updated > 0);
        }
        await client.query(`INSERT INTO background_backfill_files(name,content_hash) VALUES($1,$2)
          ON CONFLICT(name) DO UPDATE SET content_hash=EXCLUDED.content_hash, completed_at=now()`, [file.name, file.hash]);
      }
      // A separate read next tick activates this process and API peers identically.
      return false;
    } finally {
      // Destroy this session even on failure: no leaked lock or changed timeout in the request pool.
      client.release(true);
    }
  }

  private async repairIndex(client: PoolClient, name: string): Promise<void> {
    const result = await client.query<{ indisvalid: boolean }>(
      'SELECT i.indisvalid FROM pg_index i WHERE i.indexrelid=to_regclass($1)', [name]);
    if (result.rows[0]?.indisvalid === false) {
      // Identifier comes only from the closed, shipped manifest; never from the database or input.
      if (!/^[a-z_]+$/.test(name)) throw new Error('Invalid manifest index');
      await client.query(`DROP INDEX CONCURRENTLY IF EXISTS "${name}"`);
    }
  }
}
