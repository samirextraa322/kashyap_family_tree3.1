import { readFileSync } from 'fs';
import type { ConnectionOptions } from 'tls';

/**
 * TLS and pool sizing for hosted Postgres (e.g. Supabase session pooler).
 * DB_SSL_CA_FILE: PEM CA bundle; enables verified TLS. Do not also put sslmode in
 *   DATABASE_URL, because pg lets the URL's sslmode override this option.
 * DB_POOL_MAX: main connections (default 20); the lazy media journal reserves up to 2 more.
 * Total per process is DB_POOL_MAX + 2, multiplied by processes during rolling deploys.
 */
export function databaseSsl(env: NodeJS.ProcessEnv = process.env,
  read: (path: string) => string = p => readFileSync(p, 'utf8')): ConnectionOptions | undefined {
  const caFile = env.DB_SSL_CA_FILE?.trim();
  if (!caFile) return undefined;
  if (env.DATABASE_URL) {
    let options: string[];
    try { options = [...new URL(env.DATABASE_URL).searchParams.keys()].map(key => key.toLowerCase()); }
    catch { throw new Error('DATABASE_URL is not valid'); }
    if (options.includes('sslmode')) throw new Error('Remove sslmode from DATABASE_URL when DB_SSL_CA_FILE is set');
    if (options.some(key => ['ssl', 'sslcert', 'sslkey', 'sslrootcert', 'sslnegotiation', 'uselibpqcompat'].includes(key))) {
      throw new Error('Remove TLS query options from DATABASE_URL when DB_SSL_CA_FILE is set');
    }
  }
  let ca: string;
  try { ca = read(caFile); } catch (error) {
    throw new Error((error as { code?: unknown })?.code === 'ENOENT' ? 'DB_SSL_CA_FILE not found' : 'DB_SSL_CA_FILE cannot be read');
  }
  if (!ca.includes('BEGIN CERTIFICATE')) throw new Error('DB_SSL_CA_FILE must contain a PEM certificate');
  return { ca, rejectUnauthorized: true };
}

export function databasePoolMax(env: NodeJS.ProcessEnv = process.env): number {
  const raw = env.DB_POOL_MAX;
  if (raw === undefined || raw === '') return 20;
  const value = Number(raw);
  if (!Number.isInteger(value) || value < 2 || value > 100) throw new Error('DB_POOL_MAX must be an integer from 2 to 100');
  return value;
}
