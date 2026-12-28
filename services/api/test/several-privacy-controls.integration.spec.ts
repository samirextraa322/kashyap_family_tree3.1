import * as request from 'supertest';
import {twoFamilyFixture,TwoFamilyFixture} from './support/two-family-fixture';
describe('R12 privacy matrix positive controls',()=>{
 let f:TwoFamilyFixture;
 beforeAll(async()=>{f=await twoFamilyFixture('privacy_controls');},60000);
 afterAll(async()=>{await f?.close();});
 it.each([0,1])('T01/T03/T07/T08/T09: real records are reachable in place %i',async side=>{
  const home=f.sides[side];
  const get=(path:string)=>request(f.app.getHttpServer()).get(path).set('Authorization',`Bearer ${f.accounts.M.token}`).set('x-family-id',home.family);
  for(const path of [`/genealogy/people/${home.ids.personId}`,`/community/posts/${home.ids.postId}`,`/calendar/events/${home.ids.eventId}`]) {
   const answer=await get(path);expect(answer.status).toBe(200);expect(answer.text).toContain(home.marker);
  }
  const search=await get('/genealogy/search?query=ONLY');expect(search.status).toBe(200);expect(search.body.total).toBe(6);expect(search.body.items).toHaveLength(6);for(const item of search.body.items)expect(Object.values(home.ids)).toContain(item.id);
  const photo=await get(`/profile/media/${home.ids.sharedAssetId}`);expect(photo.status).toBe(200);expect((photo.body as Buffer).toString('utf8')).toContain(home.marker);
  const chat=await get('/chat/conversations');expect(chat.status).toBe(200);expect(chat.text).toContain(home.ids.conversationId);
  const inbox=await get('/notifications');expect(inbox.status).toBe(200);expect(inbox.text).toContain(home.ids.notificationId);
 });
 it('T08 / decision 28: personal direct chats remain private to their participants across place switches',async()=>{
  const get=(label:string,path:string)=>request(f.app.getHttpServer()).get(path).set('Authorization',`Bearer ${f.accounts[label].token}`).set('x-family-id',f.sides[0].family);
  const mine=await get('M','/chat/conversations');expect(mine.status).toBe(200);expect(mine.text).toContain(f.accountDirect.id);expect(mine.text).toContain(f.accountDirect.text);
  const messages=await get('M',`/chat/conversations/${f.accountDirect.id}/messages`);expect(messages.status).toBe(200);expect(messages.text).toContain(f.accountDirect.text);
  const theirs=await get('a','/chat/conversations');expect(theirs.text).not.toContain(f.accountDirect.id);expect(theirs.text).not.toContain(f.accountDirect.text);
  await get('a',`/chat/conversations/${f.accountDirect.id}/messages`).expect(404);
 });

});
