import { EventEmitter } from 'events';
import { Pool } from 'pg';
import { DatabaseService } from '../src/database/database.service';

jest.mock('pg', () => ({ Pool: jest.fn() }));
describe('DRAIN-91 isolated SQL readiness connection', () => {
  afterEach(() => { jest.clearAllMocks();jest.useRealTimers(); });
  it('uses 1s acquisition and SQL driver deadlines, shares concurrent probes, and releases a failed client destructively', async () => {
    const query=jest.fn().mockRejectedValue(new Error('fictional failure')), release=jest.fn();
    const health=Object.assign(new EventEmitter(),{connect:jest.fn(async()=>({query,release})),end:jest.fn()});
    (Pool as unknown as jest.Mock).mockImplementation(()=>health);
    const db=new DatabaseService();Object.assign(db,{pool:{options:{max:4,password:'fictional'}}});
    const [a,b]=await Promise.all([db.checkHealth(),db.checkHealth()]);
    expect(a.status).toBe('down');expect(b).toEqual(a);
    expect(Pool).toHaveBeenCalledWith(expect.objectContaining({max:1,connectionTimeoutMillis:2500,statement_timeout:1000,query_timeout:1000}));
    expect(health.connect).toHaveBeenCalledTimes(1);expect(release).toHaveBeenCalledWith(true);
    query.mockResolvedValue({rows:[{}]});expect((await db.checkHealth()).status).toBe('up');expect(release).toHaveBeenLastCalledWith(false);
  });
  it('does not start SELECT when bounded acquisition fails', async () => {
    const query=jest.fn(), release=jest.fn();
    const health=Object.assign(new EventEmitter(),{connect:jest.fn().mockRejectedValue(new Error('fictional timeout'))});
    (Pool as unknown as jest.Mock).mockImplementation(()=>health);
    const db=new DatabaseService();Object.assign(db,{pool:{options:{}}});
    expect((await db.checkHealth()).status).toBe('down');expect(query).not.toHaveBeenCalled();expect(release).not.toHaveBeenCalled();
  });
  it('destroys a hanging push permission query at 20s and never starts SQL after a late acquisition', async () => {
    jest.useFakeTimers();
    const query=jest.fn(()=>new Promise(()=>undefined)),release=jest.fn();
    const db=new DatabaseService();Object.assign(db,{pool:{connect:async()=>({query,release})}});
    const running=db.pushLeaseQuery('SELECT permission');
    const failed=expect(running).rejects.toThrow('PUSH_LEASE_TIMEOUT');
    await jest.advanceTimersByTimeAsync(20000);await failed;expect(release).toHaveBeenCalledWith(true);
    let grant!: (client: {query:typeof query;release:typeof release})=>void;
    Object.assign(db,{pool:{connect:()=>new Promise(resolve=>{grant=resolve;})}});query.mockClear();release.mockClear();
    const waiting=db.pushLeaseQuery('SELECT permission');
    const expired=expect(waiting).rejects.toThrow('PUSH_LEASE_TIMEOUT');
    await jest.advanceTimersByTimeAsync(20000);await expired;grant({query,release});await Promise.resolve();
    expect(query).not.toHaveBeenCalled();expect(release).toHaveBeenCalledWith(true);
  });

  it('bounds the whole outcome journal including COMMIT before the attempt lease ends', async () => {
    jest.useFakeTimers();const release=jest.fn();
    const query=jest.fn((sql:string)=>sql==='COMMIT'?new Promise(()=>undefined):Promise.resolve({rows:[]}));
    const db=new DatabaseService();Object.assign(db,{pool:{connect:async()=>({query,release})}});
    const journal=db.pushAttemptTransaction(async client=>{await client.query('INSERT fictional_observation');},performance.now()+19);
    const failed=expect(journal).rejects.toThrow('PUSH_LEASE_TIMEOUT');
    await jest.advanceTimersByTimeAsync(19);await failed;expect(query).toHaveBeenCalledWith('COMMIT');expect(release).toHaveBeenCalledWith(true);
  });

});
