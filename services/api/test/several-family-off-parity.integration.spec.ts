import { Role } from '@kashyap/contracts';
import { readFileSync, writeFileSync } from 'fs';
import { join } from 'path';
import { Client } from 'pg';
import { startedFamilies, StartedFamilies } from './helpers/started-families';

/** Response/status baseline: 85c854a9 (plus the empty `photos` list of a post, PHOTOS-69); lower calls: measured SPEED-59 CI dff7b3e8.
 * TRIPS-99 lowered six more (responses unchanged): the family circles are one statement instead of two (community
 * feed, detail, comments, relative invite issue and answer) and /families/mine reads without BEGIN and COMMIT. */
describe('T15 switch-off responses and database calls match 85c854a9', () => {
  let t: StartedFamilies;
  const baseline = join(__dirname,'fixtures/several-off-85c854a9.json');
  const oldSeveral=process.env.FAMILY_SEVERAL_ENABLED,oldCode=process.env.FAMILY_CODE_JOIN_ENABLED,oldRelative=process.env.RELATIVE_INVITES_ENABLED,oldHash=process.env.ACCESS_INVITE_HASH_KEY;
  beforeAll(async()=>{process.env.FAMILY_SEVERAL_ENABLED='false';process.env.FAMILY_CODE_JOIN_ENABLED='true';process.env.RELATIVE_INVITES_ENABLED='true';process.env.ACCESS_INVITE_HASH_KEY='fictional-parity-key-for-local-tests-only';t=await startedFamilies('several_off_parity');},120000);
  afterAll(async()=>{await t?.close();for(const [key,value] of [['FAMILY_SEVERAL_ENABLED',oldSeveral],['FAMILY_CODE_JOIN_ENABLED',oldCode],['RELATIVE_INVITES_ENABLED',oldRelative],['ACCESS_INVITE_HASH_KEY',oldHash]]){if(value===undefined)delete process.env[key!];else process.env[key!]=value;}});
  it('counts every statement on public and transaction clients for retained joining/family routes',async()=>{
    const who=await t.newcomer('Fictional Parity');
    const measurements: Record<string,unknown>={};
    const ids=new Map<string,string>();
    const normalize=(v:unknown):unknown=>typeof v==='string' ? v.replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi,id=>{if(!ids.has(id))ids.set(id,'UUID_'+String(ids.size+1));return ids.get(id)!;}).replace(/\d{4}-\d{2}-\d{2}T[^" ]+/g,'TIME') : Array.isArray(v)?v.map(normalize):v&&typeof v==='object'?Object.fromEntries(Object.entries(v).map(([k,x])=>[k,['token','code','link'].includes(k)?'REDACTED':normalize(x)])):v;
    const measure=async(label:string,method:'get'|'post'|'delete',url:string,body?:object,actor:{token:string}=who)=>{
      let calls=0;
      // Instrument the driver once: pooling must not count a public query again after a transaction.
      const raw=Client.prototype.query;
      const driver=jest.spyOn(Client.prototype,'query').mockImplementation(function(this:Client,...args:unknown[]){
        calls++;return Reflect.apply(raw,this,args);
      });
      try {
        const result=await t.call(actor,method,url,body);
        expect(result.status).toBeLessThan(500);
        measurements[label]={calls,status:result.status,body:normalize(result.body)};
        return result;
      } finally {driver.mockRestore();}
    };
    await measure('claims-invalid','post','/claims',{targetPersonId:'invalid',relationshipDescription:'Fictional',statementOfTruth:true});
    await measure('invitation-invalid','post','/person-invitations/redeem',{token:'invalid'});
    await measure('relative-invitation-invalid','post','/relative-invitations/answer',{token:'invalid',isMe:true});
    await measure('code-request-invalid','post','/family-code-join/requests',{kind:'INVALID'});
    await measure('family-mine','get','/families/mine');
    const started=await measure('family-start','post','/families',{clientRequestId:'90000000-0000-4000-8000-000000000001',nameEnglish:'Fictional Parity Family'});
    await measure('family-start-retry','post','/families',{clientRequestId:'90000000-0000-4000-8000-000000000001',nameEnglish:'Fictional Parity Family'});
    const branch=(await t.db.query('SELECT branch_id FROM persons WHERE id=$1',[started.body.personId])).rows[0].branch_id as string;
    const recipient=await t.newcomer('Fictional Invitee'), target=await t.person(branch,'Fictional Invitee');
    const phone=(await t.db.query('SELECT phone_number FROM user_accounts WHERE id=$1',[recipient.userId])).rows[0].phone_number as string;
    const invitation=await measure('invitation-issue','post','/person-invitations',{creationKey:'90000000-0000-4000-8000-000000000002',personId:target,recipient:{channel:'PHONE',value:phone},reason:'Fictional invitation review'});
    expect(invitation.status).toBe(201);
    await measure('invitation-redeem','post','/person-invitations/redeem',{token:invitation.body.token},recipient);
    const code=await measure('code-issue','post','/genealogy/family-codes');
    const applicant=await t.newcomer('Fictional Code Applicant'),free=await t.person(branch,'Fictional Code Place');
    await measure('code-preview','post','/family-code-join/preview',{code:code.body.code},applicant);
    const waiting=await measure('code-submit','post','/family-code-join/requests',{kind:'CLAIM_EXISTING',targetPersonId:free},applicant);
    expect(waiting.status).toBe(201);
    await measure('code-withdraw','post',`/family-code-join/requests/${waiting.body.id}/withdraw`,{},applicant);
    await measure('owner-handover-retry','post',`/families/${started.body.familyId}/owner`,{personId:started.body.personId});
    const relative=await t.newcomer('Fictional Relative'),child=await t.person(branch,'Fictional Relative');
    await t.parent(started.body.personId,child);
    const relativeInvite=await measure('relative-issue','post','/relative-invitations',{personId:child});
    expect(relativeInvite.status).toBe(201);
    await measure('relative-answer','post','/relative-invitations/answer',{token:relativeInvite.body.link.split('#')[1],isMe:true},relative);
    await measure('relative-withdraw','post','/relative-invitations/withdraw',{},relative);
    const claimant=await t.newcomer('Fictional Claimant');
    await t.f.account(undefined,Role.BRANCH_VERIFIER);
    const claimTarget=await t.f.person('Fictional Claim Place',{visibility:'PUBLIC'});
    const intent={creationKey:'90000000-0000-4000-8000-000000000003',targetPersonId:claimTarget,relationshipDescription:'Fictional identity request',statementOfTruth:true};
    const claim=await measure('claim-submit','post','/claims',intent,claimant);
    expect(claim.status).toBe(201);
    await measure('claim-resolve','post','/claims/creation-resolution',intent,claimant);
    await measure('claim-withdraw','post',`/claims/${claim.body.id}/withdraw`,{},claimant);
    await measure('leave-switch-off','post',`/families/${started.body.familyId}/leave`);
    await measure('unlink-switch-off','post',`/families/${started.body.familyId}/unlink`);
    await measure('member-remove-switch-off','delete',`/families/${started.body.familyId}/members/${recipient.userId}`);
    await measure('community-feed-off','get','/community/posts?q=Fictional');
    await measure('community-audience-off','get','/community/audience');
    const post=await measure('community-create-off','post','/community/posts',{title:'Fictional parity post',content:'Fictional parity words',category:'DISCUSSION'});
    expect(post.status).toBe(201);
    await measure('community-detail-off','get',`/community/posts/${post.body.id}`);
    await measure('community-comments-off','get',`/community/posts/${post.body.id}/comments`);
    await measure('calendar-list-off','get','/calendar/events');
    await measure('calendar-search-off','get','/calendar/browse?q=Fictional');
    const event=await measure('calendar-create-off','post','/calendar/events',{title:'Fictional parity event',eventType:'GENERAL_EVENT',audienceScope:'PUBLIC',startsAt:new Date(Date.now()+2*86400000).toISOString()});
    expect(event.status).toBe(201);
    await measure('calendar-detail-off','get',`/calendar/events/${event.body.id}`);
    await measure('calendar-roster-off','get',`/calendar/events/${event.body.id}/roster`);
    await measure('calendar-photos-off','get',`/calendar/events/${event.body.id}/photos`);
    await measure('chat-list-off','get','/chat/conversations');
    await measure('chat-blocks-off','get','/chat/blocks');
    await measure('birthdays-off','get','/life/birthdays/upcoming');
    await measure('shraddha-off','get','/life/shraddha/upcoming');
    await measure('notice-inbox-off','get','/notifications');
    await measure('notice-follows-off','get','/notifications/follows');
    await measure('notice-broadcasts-off','get','/notifications/broadcasts');
    await measure('notice-follow-create-off','post','/notifications/follows',{targetType:'IMMEDIATE_FAMILY'});
    await measure('account-export-off','get','/me/export');
    if(process.env.KFT_CAPTURE_OFF_BASELINE==='1')writeFileSync(baseline,JSON.stringify(measurements,null,2)+'\n');
    else expect(measurements).toEqual(JSON.parse(readFileSync(baseline,'utf8')));
  });
});
