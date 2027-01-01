import { Logger } from '@nestjs/common';
import { Pool } from 'pg';
import { DatabaseService } from '../src/database/database.service';
jest.mock('pg', () => ({ Pool: jest.fn() }));
describe('R13-SPEED startup JIT diagnostic', () => {
 const env = {...process.env};
 afterEach(() => {process.env={...env};jest.restoreAllMocks();jest.clearAllMocks();});
 it.each(['on','off'])('checks once at startup jit=%s',async jit=>{
  process.env.NODE_ENV='test';delete process.env.USE_PG_MEM;
  const query=jest.fn().mockResolvedValue({rows:[{jit}]}),release=jest.fn();
  (Pool as unknown as jest.Mock).mockImplementation(()=>({on:jest.fn(),connect:jest.fn().mockResolvedValue({query,release}),query:jest.fn().mockResolvedValue({rows:[]}),end:jest.fn()}));
  const warn=jest.spyOn(Logger.prototype,'warn').mockImplementation(()=>undefined);
  const db=new DatabaseService();await db.onModuleInit();
  expect(query).toHaveBeenCalledWith('SHOW jit');expect(warn.mock.calls.filter(([text])=>String(text).startsWith('DATABASE_JIT_ON'))).toHaveLength(jit==='on'?1:0);
  if(jit==='on')expect(warn).toHaveBeenCalledWith('DATABASE_JIT_ON: apply migration 172 and recycle database pool connections');
  await db.query('SELECT 1');await db.query('SELECT 1');
  expect(query.mock.calls).toEqual([['SHOW jit'],['SELECT 1',undefined],['SELECT 1',undefined]]);expect(release).toHaveBeenCalledTimes(3);await db.onModuleDestroy();
 });
});
