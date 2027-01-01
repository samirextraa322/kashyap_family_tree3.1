import { mkdtempSync, rmSync, writeFileSync } from 'fs';
import { tmpdir } from 'os';
import { join } from 'path';
import { AppConfigModule } from '../src/platform/config/app-config.module';
import { Logger } from '@nestjs/common';
import { Pool } from 'pg';
import { DatabaseService } from '../src/database/database.service';
import { databaseSsl } from '../src/database/pool-config';
import { loadAppConfig } from '../src/platform/config/app-config';
jest.mock('pg', () => ({ Pool: jest.fn() }));
describe('SAFE-61 database TLS', () => {
 const saved = { ...process.env };
 afterEach(() => { process.env = { ...saved }; jest.restoreAllMocks(); });
 const production = { NODE_ENV: 'production', DATABASE_URL: 'postgresql://fictional.invalid/db', JWT_SECRET: 'fictional-secret-with-at-least-32-characters' };
 const secret = production.JWT_SECRET;
 const realFamily = { EMAIL_OTP_HASH_KEY: secret, ACCESS_INVITE_HASH_KEY: secret, MEDIA_HMAC_SECRET: secret,
  MFA_ENCRYPTION_KEY: Buffer.alloc(32, 1).toString('base64'), AUTH_ACCESS_INVITES_ENFORCED: 'true', AUTH_EMAIL_PILOT_ENABLED: 'true',
  FAMILY_CODE_TREE_HIDE_MINORS: 'true', CLAMAV_HOST: 'clamav', EMAIL_API_KEY: 'fiction', EMAIL_SENDER: 'family@fictional-bansawali.org',
  JOIN_LINK_HOST: 'family.fictional-bansawali.org', CORS_ORIGINS: 'https://admin.fictional-bansawali.org', MIN_APP_VERSION: '1.0.0',
  REDIS_KEY_PREFIX: 'fiction', MEDIA_STORAGE_BACKEND: 's3', MEDIA_S3_BUCKET: 'fiction-media', MEDIA_REQUIRE_BUCKET_VERSIONING: 'true' };
 it('keeps the existing pilot configuration valid; real production explicitly requires a CA', () => {
  expect(loadAppConfig(production)).toMatchObject({realProduction:false});
  expect(() => loadAppConfig({ ...production, REAL_PRODUCTION: 'true' })).toThrow('requires DB_SSL_CA_FILE');
  // GUARD-70: a certificate alone is no longer enough; the other real-family settings are needed too.
  const ca = join(mkdtempSync(join(tmpdir(), 'safe-61-')), 'ca.pem');
  writeFileSync(ca, '-----BEGIN CERTIFICATE-----');
  expect(loadAppConfig({ ...production, ...realFamily, REAL_PRODUCTION: 'true', DB_SSL_CA_FILE: ca })).toMatchObject({realProduction:true});
  rmSync(ca);
  expect(() => loadAppConfig({ REAL_PRODUCTION: 'yes' })).toThrow('REAL_PRODUCTION');
 });
 it('warns at startup while the deployed pilot policy remains selected', () => {
  process.env = {...production};
  const warn = jest.spyOn(Logger.prototype,'warn').mockImplementation(() => undefined);
  const providers = Reflect.getMetadata('providers',AppConfigModule) as Array<{useFactory:()=>unknown}>;
  providers[0].useFactory();
  expect(warn).toHaveBeenCalledWith(expect.stringContaining('REAL_PRODUCTION is off'));
 });
 it.each(['ssl=0','sslcert=fictional','sslkey=fictional','sslrootcert=fictional','%73slmode=no-verify','sslnegotiation=direct','uselibpqcompat=true'])('rejects URL TLS override %s before reading the CA', option => {
  const read = jest.fn();
  expect(() => databaseSsl({DATABASE_URL:`postgresql://fictional.invalid/db?${option}`,DB_SSL_CA_FILE:'/fictional'},read)).toThrow(/Remove (sslmode|TLS query options)/);
  expect(read).not.toHaveBeenCalled();
 });
 it('never exposes filesystem errors or secret paths from CA reads', () => {
  expect(() => databaseSsl({ DB_SSL_CA_FILE: '/fictional-private-path' }, () => { throw new Error('fictional-private-path secret'); })).toThrow(/^DB_SSL_CA_FILE cannot be read$/);
 });
 it('warns before connecting without explicit certificate verification', async () => {
  process.env = { NODE_ENV: 'test' };
  const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
  (Pool as unknown as jest.Mock).mockImplementation(() => ({ on: jest.fn(), connect: async () => ({ query: async () => ({ rows: [] }), release: jest.fn() }), end: jest.fn() }));
  const db = new DatabaseService(); await db.onModuleInit(); await db.onModuleDestroy();
  expect(warn).toHaveBeenCalledWith(expect.stringContaining('DATABASE_TLS_UNVERIFIED'));
 });
});
