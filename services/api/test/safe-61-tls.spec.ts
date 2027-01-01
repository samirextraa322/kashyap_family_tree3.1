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
 it('keeps the existing pilot configuration valid; real production explicitly requires a CA', () => {
  expect(loadAppConfig(production)).toMatchObject({realProduction:false});
  expect(() => loadAppConfig({ ...production, REAL_PRODUCTION: 'true' })).toThrow('requires DB_SSL_CA_FILE');
  expect(loadAppConfig({ ...production, REAL_PRODUCTION: 'true', DB_SSL_CA_FILE: '/fictional-ca.pem' })).toMatchObject({realProduction:true});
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
