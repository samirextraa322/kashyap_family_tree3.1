import { envNumber, envOn } from '../platform/config/env-read';
import { Injectable, OnModuleInit, OnModuleDestroy, Logger } from '@nestjs/common';
import { Pool, PoolClient, QueryResult, QueryResultRow } from 'pg';
import type { IMemoryDb } from 'pg-mem';
import { invalidateRequestReads, isPureRequestRead, requestQueryTimeout, reserveRequestConnection } from './request-query-budget';
import { databasePoolMax, databaseSsl } from './pool-config';

// Preserve useful failure classes without echoing server messages, SQL, values or stacks.
const DIAGNOSTIC_SQLSTATES = new Set(['23505','23503','23502','23514','40001','40P01','57014','53300','57P01','08006','08001','28P01','42P01','42703','42501']);
const diagnosticSqlstate = (error: any): string => DIAGNOSTIC_SQLSTATES.has(error?.code) ? error.code : 'UNKNOWN';

@Injectable()
export class DatabaseService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(DatabaseService.name);
  private pool: Pool | null = null;
  private readonly deadlines = new WeakMap<PoolClient, number>();
  private journalPool: Pool | null = null;
  private healthPool: Pool | null = null;
  private healthCheck: ReturnType<DatabaseService['probeHealth']> | null = null;
  private memDb: IMemoryDb | null = null;
  private isMemoryDb = false;
  private isConnected = false;

  async onModuleInit() {
    const dbUrl = process.env.DATABASE_URL;
    const isProduction = ['production', 'staging'].includes(process.env.NODE_ENV || '');
    const isExplicitMemory = envOn('USE_PG_MEM');

    // 1. In production, pg-mem is strictly forbidden
    if (isProduction && isExplicitMemory) {
      throw new Error('FATAL SECURITY CONFIGURATION: USE_PG_MEM is strictly prohibited in production mode.');
    }

    // 2. Reject missing production database configuration rather than using dev defaults
    if (isProduction) {
      const hasUrl = !!process.env.DATABASE_URL;
      const hasExplicitConfig = !!(process.env.DB_HOST && process.env.DB_USER && process.env.DB_PASSWORD && process.env.DB_NAME);

      if (!hasUrl && !hasExplicitConfig) {
        throw new Error(
          'FATAL CONFIGURATION: Missing required production database configuration. Either DATABASE_URL or (DB_HOST, DB_USER, DB_PASSWORD, DB_NAME) must be explicitly provided in production.',
        );
      }
    }

    // 3. Fallback to pg-mem is PERMITTED ONLY when explicitly configured (USE_PG_MEM=true) in non-production.
    // Automatic fallback from real PostgreSQL failure to pg-mem is strictly removed from normal runtime.
    if (isExplicitMemory) {
      this.logger.log('Initializing in-process PostgreSQL SQL engine (pg-mem) for automated testing (USE_PG_MEM=true)...');
      this.initMemoryDb();
      return;
    }

    // Normal runtime always targets real PostgreSQL
    const dbHost = (process.env.DB_HOST && process.env.DB_HOST !== '127.0.0.1' && process.env.DB_HOST !== 'localhost')
      ? process.env.DB_HOST
      : (process.platform === 'win32'
          ? (() => {
              try {
                const { execSync } = require('child_process');
                const wslIp = execSync('wsl hostname -I', { stdio: ['pipe', 'pipe', 'ignore'] }).toString().trim().split(' ')[0];
                if (wslIp && /^\d+\.\d+\.\d+\.\d+$/.test(wslIp)) return wslIp;
              } catch { /* fall through to default host */ }
              return process.env.DB_HOST || '127.0.0.1';
            })()
          : (process.env.DB_HOST || '127.0.0.1'));
    const dbPort = envNumber('DB_PORT');
    const dbUser = process.env.DB_USER || 'kashyap_user';
    const dbPassword = process.env.DB_PASSWORD || 'kashyap_secure_dev_password';
    const dbName = process.env.DB_NAME || 'kashyap_db';

    let ssl: ReturnType<typeof databaseSsl>;
    try {
      ssl = databaseSsl();
    } catch (err) {
      // Names the TLS setting at fault (never a secret): sslmode clash, unreadable or non-PEM CA file.
      this.logger.error(`DATABASE_SSL_CONFIG_INVALID ${(err as Error).message}`);
      throw new Error('DATABASE_SSL_CONFIG_INVALID');
    }
    if (ssl?.rejectUnauthorized !== true) this.logger.warn('DATABASE_TLS_UNVERIFIED: certificate verification is not explicitly configured; set DB_SSL_CA_FILE before real production');
    this.logger.log('DATABASE_CONNECTING');
    this.pool = new Pool({
      connectionString: dbUrl,
      host: dbHost,
      port: dbPort,
      user: dbUser,
      password: dbPassword,
      database: dbName,
      max: databasePoolMax(),
      ssl,
      idleTimeoutMillis: 30000,
      connectionTimeoutMillis: 5000,
    });
    this.observePoolErrors(this.pool, 'MAIN');

    try {
      const client = await this.pool.connect();
      this.logger.log('DATABASE_CONNECTED');
      try {
        const setting = await client.query<{ jit: string }>('SHOW jit');
        if (setting.rows[0]?.jit === 'on') this.logger.warn('DATABASE_JIT_ON: apply migration 172 and recycle database pool connections');
      } finally { client.release(); }
      this.isMemoryDb = false;
      this.isConnected = true;
    } catch (err) {
      this.isConnected = false;
      this.logger.error(`DATABASE_CONNECTION_UNAVAILABLE sqlstate=${diagnosticSqlstate(err)}`);
      throw new Error('DATABASE_CONNECTION_UNAVAILABLE');
    }
  }

  private initMemoryDb() {
    // The dev-only engine is absent from production dependency deployments.
    // Load it only after onModuleInit admitted explicit non-production test mode.
    const { newDb } = require('pg-mem') as typeof import('pg-mem');
    this.memDb = newDb();
    this.isMemoryDb = true;

    // Register PostgreSQL extensions & custom functions in pg-mem
    this.memDb.public.registerFunction({
      name: 'uuid_generate_v4',
      returns: this.memDb.public.getType('text' as any) || (null as any),
      implementation: () => 'uuid-' + Math.random().toString(36).substring(2, 15) + '-' + Date.now(),
    });

    const pgAdapter = this.memDb.adapters.createPg();
    this.pool = new pgAdapter.Pool() as unknown as Pool;
    this.isConnected = true;
    this.logger.log('In-process PostgreSQL SQL engine initialized.');
  }

  private observePoolErrors(pool: Pool, kind: 'MAIN' | 'JOURNAL'): void {
    // pg-pool emits idle-client failures outside query promises. Without a
    // listener a backend restart/termination becomes an uncaught process error.
    pool.on('error', error => {
      if (kind === 'MAIN') this.isConnected = false;
      this.logger.error(`DATABASE_POOL_UNAVAILABLE pool=${kind} sqlstate=${diagnosticSqlstate(error)}`);
    });
  }

  async onModuleDestroy() {
    if(this.healthPool)await this.healthPool.end();
    if(this.journalPool)await this.journalPool.end();
    if (this.pool) {
      await this.pool.end();
      this.isConnected = false;
      this.logger.log('Database pool disconnected.');
    }
  }

  async query<R extends QueryResultRow = any, I extends any[] = any[]>(
    text: string,
    params?: I,
    client?: PoolClient,
  ): Promise<QueryResult<R>> {
    if (client) {
      return client.query<R>(text, params);
    }
    if (!this.pool) {
      throw new Error('Database pool is not initialized');
    }
    const start = Date.now();
    try {
      let res: QueryResult<R>;
      const connection = await this.getClient();
      try { res = await connection.query<R>(text, params); }
      finally { connection.release(); }
      const duration = Date.now() - start;
      if (duration > 100) {
        this.logger.warn(`DATABASE_QUERY_SLOW durationMs=${duration}`);
      }
      return res;
    } catch (err) {
      this.logger.error(`DATABASE_QUERY_UNAVAILABLE sqlstate=${diagnosticSqlstate(err)}`);
      throw err;
    }
  }

  /** Push claim and permission queries each have a 20s acquisition/query budget. */
  pushLeaseQuery<R extends QueryResultRow = Record<string, unknown>>(text: string, params: unknown[] = []): Promise<QueryResult<R>> {
    return this.pushLeaseClient(client => client.query<R>(text, params), performance.now() + 20000);
  }

  /** Journal provider outcomes before the attempt lease ends, including acquisition and COMMIT. */
  pushAttemptTransaction<T>(callback: (client: PoolClient) => Promise<T>, deadlineAt: number): Promise<T> {
    return this.pushLeaseClient(async client => {
      await client.query('BEGIN');
      try {
        const result = await callback(client);
        await client.query('COMMIT');
        return result;
      } catch (error: unknown) { await client.query('ROLLBACK'); throw error; }
    }, deadlineAt);
  }

  private pushLeaseClient<T>(work: (client: PoolClient) => Promise<T>, deadlineAt: number): Promise<T> {
    if (!this.pool) return Promise.reject(new Error('DATABASE_UNAVAILABLE'));
    if (performance.now() >= deadlineAt) return Promise.reject(new Error('PUSH_LEASE_TIMEOUT'));
    const pool = this.pool;
    return new Promise<T>((resolve, reject) => {
      let client: PoolClient | undefined;
      let expired = false;
      const timer = setTimeout(() => {
        expired = true;
        client?.release(true);
        client = undefined;
        reject(new Error('PUSH_LEASE_TIMEOUT'));
      }, Math.max(0, deadlineAt - performance.now()));
      void (async () => {
        try {
          const acquired = await pool.connect();
          if (expired) { acquired.release(true); return; }
          if (performance.now() >= deadlineAt) { acquired.release(true); reject(new Error('PUSH_LEASE_TIMEOUT')); return; }
          client = acquired;
          const result = await work(client);
          if (!expired) { client.release(); client = undefined; resolve(result); }
        } catch (error: unknown) {
          if (!expired) { client?.release(true); client = undefined; reject(error); }
        } finally { clearTimeout(timer); }
      })();
    });
  }

  /** Autocommit write evidence must survive caller rollback, including saturated worker pools. */
  async journalQuery(text:string,params:any[]=[]):Promise<QueryResult> {
    if(!this.pool||this.isMemoryDb)throw new Error('Real PostgreSQL required for media write journal');
    // pg-pool deliberately makes password non-enumerable; spreading options loses it.
    if(!this.journalPool) {
      this.journalPool=new Pool({...this.pool.options,password:this.pool.options.password,max:2,connectionTimeoutMillis:5000,query_timeout:10000});
      this.observePoolErrors(this.journalPool, 'JOURNAL');
    }
    return this.journalPool.query(text,params);
  }

  async getClient(): Promise<PoolClient> {
    if (!this.pool) {
      throw new Error('Database pool is not initialized');
    }
    const relinquish = await reserveRequestConnection();
    let client: PoolClient;
    try { client = await this.pool.connect(); }
    catch (error) { relinquish(); throw error; }
    const deadline = requestQueryTimeout() ?? 0;
    try {
      if (!this.isMemoryDb && (this.deadlines.get(client) ?? 0) !== deadline) {
        await client.query(deadline ? `SET statement_timeout = ${deadline}` : 'RESET statement_timeout');
      }
      this.deadlines.set(client, deadline);
    } catch (error) { client.release(true); relinquish(); throw error; }
    const deadlines = this.deadlines;
    let released = false;
    return new Proxy(client, {
      get(target, property) {
        if (property === 'release') return (error?: Error | boolean): void => {
          if (released) return;
          released = true;
          target.release(error);
          relinquish();
        };
        if (property === 'query') return (...args: unknown[]) => {
          const sql = typeof args[0] === 'string' ? args[0] : (args[0] as {text?: string} | undefined)?.text;
          if (sql && (/^\s*(?:SET|RESET)\b[\s\S]*\bstatement_timeout\b/i.test(sql)
            || /\bset_config\s*\(\s*'statement_timeout'/i.test(sql))) {
            deadlines.set(target, NaN);
          }
          // WITH remains conservative: SQL keywords alone cannot prove function purity.
          // initialize_family_photo writes even when reached through a SELECT subquery.
          if (sql && !isPureRequestRead() && !/^\s*(?:BEGIN|COMMIT|ROLLBACK)\s*;?\s*$/i.test(sql) && (!/^\s*(SELECT|SHOW)\b/i.test(sql)
            || /\b(?:initialize_family_photo|set_config|nextval|setval|pg_notify)\s*\(/i.test(sql))) invalidateRequestReads();
          return Reflect.apply(target.query, target, args);
        };
        const value: unknown = Reflect.get(target, property);
        return typeof value === 'function' ? value.bind(target) : value;
      },
    });
  }

  async transaction<T>(callback: (client: PoolClient) => Promise<T>): Promise<T> {
    const client = await this.getClient();
    try {
      await client.query('BEGIN');
      const result = await callback(client);
      await client.query('COMMIT');
      return result;
    } catch (err) {
      await client.query('ROLLBACK');
      throw err;
    } finally {
      client.release();
    }
  }

  /** Several plain reads on one connection, without BEGIN and COMMIT. Under READ COMMITTED every statement
   * sees what is committed when it starts, inside a transaction or not, so they add two trips and nothing else.
   * Only for SELECTs that lock nothing: a write or a row lock belongs in transaction().
   */
  async reading<T>(callback: (client: PoolClient) => Promise<T>): Promise<T> {
    const client = await this.getClient();
    try { return await callback(client); }
    finally { client.release(); }
  }

  getIsMemoryDb(): boolean {
    return this.isMemoryDb;
  }

  isReady(): boolean {
    return this.isConnected && this.pool !== null;
  }

  async checkHealth(): Promise<{ status: 'up' | 'down'; latencyMs: number; isMemoryDb: boolean; error?: string }> {
    if (!this.healthCheck) this.healthCheck = this.probeHealth().finally(() => { this.healthCheck = null; });
    return this.healthCheck;
  }

  private async probeHealth(): Promise<{ status: 'up' | 'down'; latencyMs: number; isMemoryDb: boolean; error?: string }> {
    const start = Date.now();
    let client: PoolClient | undefined;
    let failed = false;
    try {
      if (!this.pool) throw new Error('DATABASE_UNAVAILABLE');
      if (this.isMemoryDb) await this.query('SELECT 1');
      else {
        // A separate single health connection cannot queue behind ordinary requests.
        // The first connection crosses countries (TLS and sign-in), so it gets 2.5 s.
        // Driver acquisition and statement deadlines stop/release the underlying work.
        this.healthPool ??= new Pool({ ...this.pool.options, password: this.pool.options.password,
          max: 1, connectionTimeoutMillis: 2500, statement_timeout: 1000, query_timeout: 1000 });
        if (this.healthPool.listenerCount('error') === 0) this.observePoolErrors(this.healthPool, 'MAIN');
        client = await this.healthPool.connect();
        await client.query('SELECT 1');
      }
      this.isConnected = true;
      return {
        status: 'up',
        latencyMs: Date.now() - start,
        isMemoryDb: this.isMemoryDb,
      };
    } catch {
      failed = true;
      this.isConnected = false;
      return {
        status: 'down',
        latencyMs: Date.now() - start,
        isMemoryDb: this.isMemoryDb,
        error: 'DATABASE_UNAVAILABLE',
      };
    } finally { client?.release(failed); }
  }
}
