import {twoFamilyFixture,TwoFamilyFixture} from './support/two-family-fixture';
import {privacyState} from './support/privacy-state';
describe('R12 mutation ledger positive controls',()=>{
 let f:TwoFamilyFixture;
 beforeAll(async()=>{f=await twoFamilyFixture('privacy_ledger');},60000);
 afterAll(async()=>{await f?.close();});
 it('T01: committed row writes are visible and application rollbacks leave no mutation',async()=>{
  const before=await privacyState(f);
  await f.db.query("UPDATE persons SET occupation='AONLY-ledger-control' WHERE id=$1",[f.sides[0].ids.M]);
  const committed=await privacyState(f);expect(committed.persons).not.toBe(before.persons);
  await expect(f.db.transaction(async client=>{
   await client.query("UPDATE persons SET occupation='BONLY-rollback-control' WHERE id=$1",[f.sides[1].ids.M]);
   throw new Error('Fictional rollback control');
  })).rejects.toThrow('Fictional rollback control');
  expect(await privacyState(f)).toEqual(committed);
 });
 it('T01: autonomous journal writes cannot evade the ledger',async()=>{
  const before=await privacyState(f);
  await f.db.journalQuery('UPDATE media_upload_intents SET byte_size=byte_size+1 WHERE id=(SELECT id FROM media_upload_intents ORDER BY id LIMIT 1)');
  expect((await privacyState(f)).media_upload_intents).not.toBe(before.media_upload_intents);
 });
});
