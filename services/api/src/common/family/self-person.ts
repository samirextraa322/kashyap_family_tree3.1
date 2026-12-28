import {ForbiddenException} from '@nestjs/common';
import {familySqlScopeEnabled,requestPlace} from './request-place';
interface MembershipClient {
 query(sql:string,params:unknown[]):Promise<{rows:Array<{person_id:string|null}>}>;
}
/** Caller holds the account row lock. Keep the live membership locked through the self edit. */
export async function selfPersonForUpdate(client:MembershipClient,accountId:string,legacyPerson:string|null):Promise<string|null> {
 if(!familySqlScopeEnabled())return legacyPerson;
 const place=requestPlace();
 const refuse=()=>new ForbiddenException({errorCode:'FAMILY_NOT_CHOSEN',message:'Choose an available family.'});
 if(!place){if(!legacyPerson)return null;throw refuse();}
 if(place.accountId!==accountId)throw refuse();
 const membership=(await client.query(`SELECT m.person_id FROM family_memberships m
   LEFT JOIN persons p ON p.id=m.person_id AND p.family_id=m.family_id
   WHERE m.account_id=$1 AND m.family_id=$2 AND m.status='ACTIVE'
     AND (m.person_id IS NULL OR (p.claimed_user_id=$1 AND p.is_claimed)) FOR SHARE OF m`,[accountId,place.familyId])).rows[0];
 if(!membership)throw refuse();
 return membership.person_id;
}
