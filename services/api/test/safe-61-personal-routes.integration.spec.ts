import * as request from 'supertest';
import { ImageDerivativesService } from '../src/media/image-derivatives.service';
import type sharpFactory from 'sharp';
import { twoFamilyFixture, TwoFamilyFixture } from './support/two-family-fixture';

const sharp: typeof sharpFactory = require('sharp');

/** SAFE-61: real guards and repositories, fictional data, all ten routes × four denied actors. */
describe('SAFE-61 personal route boundaries', () => {
 let f: TwoFamilyFixture;
 let revoked: string;
 beforeAll(async () => {
  f = await twoFamilyFixture('safe61_personal');
  const images = f.moduleRef.get(ImageDerivativesService);
  // The fixture's asset row has no real picture behind it: upload one the way the app does.
  const png = (await sharp({create:{width:8,height:8,channels:3,background:{r:200,g:40,b:40}}}).png().toBuffer()).toString('base64');
  const uploaded = await request(f.app.getHttpServer()).post('/profile/photo').set('Authorization', `Bearer ${f.accounts.a.token}`)
   .set('x-family-id', f.sides[0].family).send({mimeType:'image/png', dataBase64:png});
  expect({status:uploaded.status,body:uploaded.status<300?'':uploaded.body}).toEqual({status:201,body:''});
  // The fixture's own mutation recorder (no real server has it) would make the picture worker wait for itself.
  await f.db.query(`DO $$ DECLARE t record; BEGIN
   FOR t IN SELECT tgname FROM pg_trigger WHERE tgrelid='media_upload_intents'::regclass AND NOT tgisinternal AND tgname LIKE 'privacy_test%'
   LOOP EXECUTE format('DROP TRIGGER %I ON media_upload_intents', t.tgname); END LOOP; END $$`);
  expect(await images.processPending(10)).toBeGreaterThan(0);
  revoked = await f.token(f.accounts.a.id);
  const payload = JSON.parse(Buffer.from(revoked.split('.')[1], 'base64url').toString('utf8')) as {sid:string};
  await f.db.query('UPDATE user_sessions SET revoked_at=NOW() WHERE id=$1', [payload.sid]);
 }, 60000);
 afterAll(async () => { await f?.close(); });
 const routes = [
  ['/genealogy/people/:id', 'a'],
  ['/genealogy/people/:id/tree', 'a'],
  ['/genealogy/people/:id/photo', 'a'],
  ['/claims/:id', 'claimId'],
  ['/chat/conversations/:id', 'conversationId'],
  ['/chat/conversations/:id/messages', 'conversationId'],
  ['/calendar/events/:id', 'eventId'],
  ['/calendar/events/:id/roster', 'eventId'],
  ['/calendar/events/:id/history', 'eventId'],
  ['/community/posts/:id', 'postId'],
 ] as const;
 it.each(routes)('%s denies foreign, half-approved, suspended and signed-out sessions', async (route, kind) => {
  const side = f.sides[0];
  const path = route.replace(':id', side.ids[kind]);
  const own = await request(f.app.getHttpServer()).get(path).set('Authorization', `Bearer ${f.accounts.a.token}`).set('x-family-id', side.family);
  expect({route,status:own.status}).toEqual({route,status:200});
  for (const [label, token] of [['foreign',f.accounts.b.token],['half-approved',f.accounts.waiting.token],['suspended',f.accounts.suspended.token],['signed-out',revoked],['missing','']] as const) {
   let probe = request(f.app.getHttpServer()).get(path).set('x-family-id', side.family);
   if (token) probe = probe.set('Authorization', `Bearer ${token}`);
   const response = await probe;
   expect({route,label,denied:[401,403,404].includes(response.status)}).toEqual({route,label,denied:true});
   const wire = JSON.stringify(response.body);
   expect(wire).not.toContain('AONLY');
   expect(wire).not.toContain(side.ids[kind]);
  }
 }, 30000);
});
