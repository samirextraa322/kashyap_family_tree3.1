import {preparePrivacyState} from './privacy-state';
import { mkdtempSync,rmSync } from 'fs';
import { join } from 'path';
import { tmpdir } from 'os';
import { MediaStorageService } from '../../src/media/media-storage.service';
import { randomUUID, createHash } from 'crypto';
import { ThrottlerStorage } from '@nestjs/throttler';
import { APP_CONFIG, AppConfig } from '../../src/platform/config/app-config';
import { privacyApp } from './privacy-app';

/** Only fictional records. Each place has distinct canaries, including the shared accounts. */
export async function twoFamilyFixture(name: string) {
  const previousStorage=process.env.STORAGE_PATH;
  const storageRoot=mkdtempSync(join(tmpdir(),'kft-privacy-'));
  process.env.STORAGE_PATH=storageRoot;
  const previousSeveral=process.env.FAMILY_SEVERAL_ENABLED;
  process.env.FAMILY_SEVERAL_ENABLED='true';
  const previousHash=process.env.ACCESS_INVITE_HASH_KEY;
  process.env.ACCESS_INVITE_HASH_KEY='fictional-privacy-fixture-key-0123456789';
  const f = await privacyApp(name);
  const config = f.app.get<AppConfig>(APP_CONFIG);
  jest.spyOn(f.moduleRef.get<ThrottlerStorage>(ThrottlerStorage, { strict: false }), 'increment')
    .mockResolvedValue({ totalHits: 1, timeToExpire: 60, isBlocked: false, timeToBlockExpire: 0 });
  const id = async (sql: string, args: unknown[] = []) =>
    (await f.db.query<{ id: string }>(sql, args)).rows[0].id;
  const a = (await f.db.query<{family_id:string}>('SELECT family_id FROM branches WHERE id=$1',[f.branchId])).rows[0].family_id;
  await f.db.query("UPDATE families SET name_english='AONLY-family',name_nepali='AONLY-family' WHERE id=$1",[a]);
  await f.db.query("UPDATE branches SET name_english='AONLY-branch',name_nepali='AONLY-branch' WHERE id=$1",[f.branchId]);
  const b = await id("INSERT INTO families(name_english,name_nepali) VALUES('BONLY-family','BONLY-family') RETURNING id");
  const unavailableFamily=await id("INSERT INTO families(name_english,name_nepali) VALUES('UNRELATED-family','UNRELATED-family') RETURNING id");
  const branchB = await id("INSERT INTO branches(code,name_english,name_nepali,family_id) VALUES('BONLY-branch','BONLY-branch','BONLY-branch',$1) RETURNING id",[b]);
  const accounts: Record<string,{id:string;token:string}> = {};
  for (const label of ['M','a','b','admin','outsider','waiting','left','suspended']) {
    const userId = await f.account();
    await f.db.query('DELETE FROM user_roles WHERE user_id=$1',[userId]);
    accounts[label] = {id:userId,token:await f.token(userId)};
  }
  const sides: Array<{family:string;marker:string;ids:Record<string,string>;extraIds:string[]}> = [];
  for (const [family,branch,marker,labels] of [[a,f.branchId,'AONLY',['M','a','admin','suspended']],[b,branchB,'BONLY',['M','b','admin','left']]] as const) {
    const ids: Record<string,string> = {familyId:family,branchId:branch};
    for (const label of [...labels,'minor','deceased','unclaimed']) {
      const person = await id(`INSERT INTO persons(family_id,branch_id,gender,living_status,profile_visibility,birth_date_ad)
        VALUES($1,$2,'UNKNOWN',$3,'PUBLIC',$4) RETURNING id`,[family,branch,label==='deceased'?'DECEASED':'LIVING',label==='minor'?'2020-01-01':'1980-01-01']);
      await f.db.query("INSERT INTO person_names(person_id,language,first_name,last_name,full_name,is_primary) VALUES($1,'en',$2,$2,$2,true)",[person,`${marker}-${label}`]);
      ids[label]=person;
      if (accounts[label]) {
        await f.db.transaction(async tx => {
          await tx.query("SET LOCAL kft.several_family_fixture='on'");
          await tx.query('UPDATE persons SET claimed_user_id=$1,is_claimed=true WHERE id=$2',[accounts[label].id,person]);
          await tx.query('UPDATE user_accounts SET person_id=COALESCE(person_id,$2) WHERE id=$1',[accounts[label].id,person]);
          await tx.query("INSERT INTO user_roles(user_id,role,branch_id) VALUES($1,'VERIFIED_MEMBER',$2)",[accounts[label].id,branch]);
          await tx.query('INSERT INTO family_memberships(account_id,family_id,person_id,role) VALUES($1,$2,$3,$4)',[accounts[label].id,family,person,label==='admin'&&family===a?'ADMIN':'MEMBER']);
        });
      }
    }
    const author=accounts[family===a?'a':'b'].id;
    ids.personId=ids.unclaimed;ids.userId=author;ids.accountId=author;
    ids.postId=await id("INSERT INTO community_posts(author_user_id,family_id,title,content,category,status,audience) VALUES($1,$2,$3::text,$3::text,'DISCUSSION','PUBLISHED','EVERYONE') RETURNING id",[author,family,`${marker}-post`]);
    ids.eventId=await id("INSERT INTO calendar_events(host_user_id,family_id,title,event_type,audience_scope,is_public,starts_at) VALUES($1,$2,$3,'GENERAL_EVENT','PUBLIC',true,NOW()+INTERVAL '2 days') RETURNING id",[author,family,`${marker}-event`]);
    ids.documentId=await id('INSERT INTO cultural_documents(slug,family_id) VALUES($1,$2) RETURNING id',[`${marker}-document`,family]);
    await f.db.query("INSERT INTO cultural_revisions(document_id,revision,state,title_nepali,title_english,content_nepali,content_english,category,provenance,author_id) VALUES($1,1,'DRAFT',$2::text,$2::text,$2::text,$2::text,'HISTORY',$2::text,$3)",[ids.documentId,`${marker}-document`,author]);
    ids.claimId=await id("INSERT INTO profile_claims(target_person_id,claimant_user_id,relationship_description) VALUES($1,$2,$3) RETURNING id",[ids.unclaimed,author,`${marker}-claim`]);
    ids.requestId=await id("INSERT INTO genealogy_change_requests(target_person_id,requester_user_id,request_type,proposed_changes,reason) VALUES($1,$2,'UPDATE_PERSON',$3,$4) RETURNING id",[ids.unclaimed,author,JSON.stringify({notes:`${marker}-change`}),`${marker}-change`]);
    ids.codeId=await id('INSERT INTO family_codes(issuer_account_id,issuer_person_id,code_hash) VALUES($1,$2,$3) RETURNING id',[author,ids[family===a?'a':'b'],createHash('sha256').update(`${marker}-fictional`).digest('hex')]);
    ids.conversationId=await id("INSERT INTO chat_conversations(created_by,title,family_id,conversation_type,family_scope_version,is_group) VALUES($1,$2,$3,'GROUP',1,true) RETURNING id",[author,`${marker}-chat`,family]);
    await f.db.query('INSERT INTO chat_participants(conversation_id,user_id) VALUES($1,$2),($1,$3)',[ids.conversationId,author,accounts.M.id]);
    ids.messageId=await id('INSERT INTO chat_messages(conversation_id,sender_id,message_text) VALUES($1,$2,$3) RETURNING id',[ids.conversationId,author,`${marker}-message`]);
    const filename=`avatar_${randomUUID()}.png`;
    const photo=Buffer.concat([Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=','base64'),Buffer.from(`${marker}-photo`)]);
    const location=await f.app.get(MediaStorageService).put('private-profiles',filename,photo,'image/png',author);
    ids.assetId=await id(`INSERT INTO media_assets(uploader_user_id,storage_key,bucket,file_name,mime_type,byte_size,is_private,quarantine_status,retention_status,storage_path,sha256_checksum)
      VALUES($1,$2,'private-profiles',$2,'image/png',$3,true,'CLEAN','ACTIVE',$4,$5) RETURNING id`,[author,filename,photo.length,location,createHash('sha256').update(photo).digest('hex')]);
    await f.db.query('UPDATE persons SET avatar_asset_id=$1 WHERE id=$2',[ids.assetId,ids[family===a?'a':'b']]);
    const sharedFilename=`avatar_${randomUUID()}.png`;
    const sharedLocation=await f.app.get(MediaStorageService).put('private-profiles',sharedFilename,photo,'image/png',accounts.M.id);
    ids.sharedAssetId=await id(`INSERT INTO media_assets(uploader_user_id,storage_key,bucket,file_name,mime_type,byte_size,is_private,quarantine_status,retention_status,storage_path,sha256_checksum)
      VALUES($1,$2,'private-profiles',$2,'image/png',$3,true,'CLEAN','ACTIVE',$4,$5) RETURNING id`,[accounts.M.id,sharedFilename,photo.length,sharedLocation,createHash('sha256').update(photo).digest('hex')]);
    await f.db.query('UPDATE persons SET avatar_asset_id=$1 WHERE id=$2',[ids.sharedAssetId,ids.M]);
    ids.broadcastId=await id("INSERT INTO notification_broadcasts(created_by_user_id,request_id,title,body,scope,family_id) VALUES($1,$2,$3::text,$3::text,'ALL',$4) RETURNING id",[author,randomUUID(),`${marker}-notice`,family]);
    await f.db.query('INSERT INTO notification_broadcast_recipients(broadcast_id,user_id) VALUES($1,$2),($1,$3)',[ids.broadcastId,author,accounts.M.id]);
    const outbox=await id("INSERT INTO audit_outbox(action,entity_type,entity_id,family_id) VALUES('NOTIFICATION_BROADCAST_CREATED','NOTIFICATION_BROADCAST',$1,$2) RETURNING id",[ids.broadcastId,family]);
    ids.intentId=outbox;
    ids.deliveryId=await id("INSERT INTO notification_dispatches(outbox_id,recipient_user_id,channel,event_type,payload) VALUES($1,$2,'PUSH','NOTIFICATION_BROADCAST_CREATED','{}') RETURNING id",[outbox,accounts.M.id]);
    ids.notificationId=await id("INSERT INTO notification_inbox(outbox_id,recipient_user_id,category,action,message,destination,family_id) VALUES($1,$2,'BROADCAST','NOTIFICATION_BROADCAST_CREATED',$3,'/broadcasts',$4) RETURNING id",[outbox,accounts.M.id,`${marker}-notice`,family]);
    if(family===a) {
      ids.waitingId=await id("INSERT INTO family_code_join_requests(family_id,code_id,account_id,issuer_account_id,issuer_person_id,kind,target_person_id,note) VALUES($1,$2,$3,$4,$5,'CLAIM_EXISTING',$6,'AONLY-waiting') RETURNING id",[family,ids.codeId,accounts.waiting.id,author,ids.a,ids.unclaimed]);
      await f.db.query('INSERT INTO family_code_uses(code_id,account_id,issuer_person_id) VALUES($1,$2,$3)',[ids.codeId,accounts.waiting.id,ids.a]);
    }
    sides.push({family,marker,ids,extraIds:[]});
  }
  const directId=await id("INSERT INTO chat_conversations(created_by,title,conversation_type,direct_key,is_group,family_scope_version) VALUES($1,'ACCOUNT-DIRECT-M-b','DIRECT',$2,false,1) RETURNING id",[accounts.M.id,[accounts.M.id,accounts.b.id].sort().join(':')]);
  await f.db.query('INSERT INTO chat_participants(conversation_id,user_id) VALUES($1,$2),($1,$3)',[directId,accounts.M.id,accounts.b.id]);
  const directMessageId=await id("INSERT INTO chat_messages(conversation_id,sender_id,message_text) VALUES($1,$2,'BONLY-account-direct-message') RETURNING id",[directId,accounts.b.id]);
  const accountDirect={id:directId,messageId:directMessageId,text:'BONLY-account-direct-message'};
  await f.db.query("UPDATE branches SET name_english='AONLY-reference-branch',name_nepali='AONLY-reference-branch',mool_ghar='AONLY-unavailable',kuldevata='AONLY-unavailable',description='AONLY-reference-branch' WHERE family_id=$1 AND id<>$2",[a,f.branchId]);
  for(const side of sides)side.extraIds=(await f.db.query<{id:string}>('SELECT id FROM persons WHERE family_id=$1 UNION SELECT id FROM branches WHERE family_id=$1',[side.family])).rows.map(row=>row.id).filter(value=>!Object.values(side.ids).includes(value));
  await f.db.query("UPDATE family_memberships SET status='ENDED',ended_at=NOW(),person_id=NULL,role='MEMBER' WHERE account_id=$1",[accounts.left.id]);
  await f.db.query('UPDATE user_accounts SET is_suspended=true WHERE id=$1',[accounts.suspended.id]);
  await f.db.query('UPDATE user_accounts SET family_photo_initialized=true');
  config.severalFamilies.enabled=true;
  await preparePrivacyState(f.db);
  return {...f,accounts,sides,accountDirect,storageRoot,unavailableFamily,unknown:randomUUID(),close:async()=>{config.severalFamilies.enabled=false;await f.close();rmSync(storageRoot,{recursive:true,force:true});if(previousStorage===undefined)delete process.env.STORAGE_PATH;else process.env.STORAGE_PATH=previousStorage;if(previousHash===undefined)delete process.env.ACCESS_INVITE_HASH_KEY;else process.env.ACCESS_INVITE_HASH_KEY=previousHash;if(previousSeveral===undefined)delete process.env.FAMILY_SEVERAL_ENABLED;else process.env.FAMILY_SEVERAL_ENABLED=previousSeveral;}};
}
export type TwoFamilyFixture = Awaited<ReturnType<typeof twoFamilyFixture>>;
