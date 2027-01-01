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
  private memDb: IMemoryDb | null = null;
  private isMemoryDb = false;
  private isConnected = false;

  async onModuleInit() {
    const dbUrl = process.env.DATABASE_URL;
    const isProduction = ['production', 'staging'].includes(process.env.NODE_ENV || '');
    const isExplicitMemory = process.env.USE_PG_MEM === 'true';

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
    const dbPort = parseInt(process.env.DB_PORT || '5434', 10);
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

  getIsMemoryDb(): boolean {
    return this.isMemoryDb;
  }

  isReady(): boolean {
    return this.isConnected && this.pool !== null;
  }

  async checkHealth(): Promise<{ status: 'up' | 'down'; latencyMs: number; isMemoryDb: boolean; error?: string }> {
    const start = Date.now();
    try {
      await this.query('SELECT 1');
      this.isConnected = true;
      return {
        status: 'up',
        latencyMs: Date.now() - start,
        isMemoryDb: this.isMemoryDb,
      };
    } catch {
      this.isConnected = false;
      return {
        status: 'down',
        latencyMs: Date.now() - start,
        isMemoryDb: this.isMemoryDb,
        error: 'DATABASE_UNAVAILABLE',
      };
    }
  }
}
