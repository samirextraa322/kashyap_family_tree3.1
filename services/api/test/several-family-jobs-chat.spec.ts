import { eachFamilyJob, runFamilyJob } from '../src/common/family/family-job';
import { familySqlScopeEnabled, registerFamilySqlPolicy, requestPlace, runFamilyRequest } from '../src/common/family/request-place';
import { chatFamilySql } from '../src/modules/chat/chat-family';
import { birthdayNoticeStillValid } from '../src/modules/calendar/birthday-eligibility';

const a='10000000-0000-4000-8000-000000000001', b='10000000-0000-4000-8000-000000000002';
describe('T07-T09 explicit worker and conversation scope',()=>{
 it('T15 disabled jobs add no statements and chat predicates stay empty',async()=>{
   expect(familySqlScopeEnabled()).toBe(false);
   const query=jest.fn();
   expect(await eachFamilyJob({query},async()=>1)).toBeUndefined();
   expect(query).not.toHaveBeenCalled();expect(chatFamilySql('c','$1')).toBe('');
 });
 it('T09 runs each family in isolation and does not inherit a previous request',async()=>{
   const unregister=registerFamilySqlPolicy(()=>true);
   const query=jest.fn().mockResolvedValue({rows:[{id:a},{id:b}]});
   const seen:string[]=[];
   try{
     expect(await eachFamilyJob({query},async()=>{seen.push(requestPlace()!.familyId);await Promise.resolve();return 1;})).toBe(2);
     expect(seen).toEqual([a,b]);expect(requestPlace()).toBeUndefined();
     await expect(runFamilyJob(a,async()=>{expect(requestPlace()!.familyId).toBe(a);throw new Error('fictional failure');})).rejects.toThrow('fictional failure');
     expect(requestPlace()).toBeUndefined();
   }finally{unregister();}
 });
 it('T08 personal chats are independent of selection, groups require current source membership',()=>{
   const unregister=registerFamilySqlPolicy(()=>true);
   try{
     for(const family of [a,b])runFamilyJob(family,()=>{
       const sql=chatFamilySql('c','$1');
       expect(sql).toContain("c.conversation_type='DIRECT'");expect(sql).toContain('c.family_id IS NULL');
       expect(sql).toContain(`c.family_id='${family}'::uuid`);expect(sql).toContain("chat_place.status='ACTIVE'");
     });
   }finally{unregister();}
 });
 it('T09 birthday delivery rechecks the membership of the source person',()=>{
   const unregister=registerFamilySqlPolicy(()=>true);
   try{expect(birthdayNoticeStillValid('$1','$2')).toContain('live_place.family_id=bp.family_id');}
   finally{unregister();}
 });
});
