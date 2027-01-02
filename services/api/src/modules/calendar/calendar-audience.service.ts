import { accountPersonSql, selectedRoleSql, selectedAccountRolesSql } from '../../common/family/request-place';
import { branchHidden } from '../../database/repositories/branch-wall';
import { ApplicationSettingsService } from '../application-settings/application-settings.service';
import { Injectable, BadRequestException, ForbiddenException, ConflictException } from '@nestjs/common';
import { createHash } from 'crypto';
import { DatabaseService } from '../../database/database.service';
import { AuditOutboxRepository } from '../../database/repositories/audit-outbox.repository';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { EventAudienceScope, GenealogyAudienceSelection, PrivacyVisibility, Role } from '@kashyap/contracts';
import type { PoolClient } from 'pg';
import { livingMinorSql } from '../../common/privacy/known-minor';
import { survivorsOf } from '../../database/repositories/person-merge';
import { FamilyCirclesService, PrivacyEngineService, type ViewerContext } from '../genealogy';
import { verifiedCalendarIdentity } from './calendar-eligibility';
import { assertOrganizerLinkedForFamilyScope } from './calendar-organizer-policy';
import {
  buildAudienceGroup,
  buildViewerContext,
  organizerSeesSql,
  formatRelativesWithoutAppLabel,
  parseDefaultOrBothFamiliesSelection,
  parsePeopleSelection,
  PresetBasisEdge,
  PresetBasisNode,
  PresetPersonRow,
  PresetQueryExecutor,
  PresetRecipientRow,
  resolveDefaultFamilySubgraph,
  stripClaimedUserForBasis,
} from './calendar-audience-presets';

/**
 * First cut in SQL; the organizer's family circles then decide ({@link CalendarAudienceService.listed}).
 * An open page never offers a living child; close family reaches them through the circles.
 */
const visible=()=>`p.is_archived=FALSE AND p.is_minor_protected=FALSE AND (p.profile_visibility IN ('IMMEDIATE_FAMILY','VERIFIED_COMMUNITY','RELATIVES')
 OR (p.profile_visibility='PUBLIC' AND NOT ${livingMinorSql('p')}))`;

interface InvitableRow {id:string;profile_visibility?:PrivacyVisibility;is_archived?:boolean;branch_id?:string|null;claimed_user_id?:string|null}

interface AudienceBasis { nodes:Array<{id:string}>; edges:Array<Record<string,unknown>>; recipients:Array<{personId:string}> }

@Injectable()
export class CalendarAudienceService {
 // PRF-04 / AC-PRF-04-4: the preview lists Persons through the same engine decision as profile, search and tree.
 private readonly privacy=new PrivacyEngineService();
 constructor(private readonly db:DatabaseService,private readonly audit:AuditOutboxRepository,private readonly settings:ApplicationSettingsService,private readonly circles:FamilyCirclesService){}
 selection(input:any):GenealogyAudienceSelection {
  if(!input||typeof input!=='object'||Array.isArray(input))throw new BadRequestException('Choose branch, generation, verified descendants or a family preset');
  if(input.type==='DEFAULT'||input.type==='BOTH_FAMILIES'){
   return parseDefaultOrBothFamiliesSelection(input as Record<string,unknown>);
  }
  if(input.type==='PEOPLE')return parsePeopleSelection(input as Record<string,unknown>);
  allowedFields(input,['type','branchId','generation','ancestorPersonId']);
  if(input.type==='BRANCH'){
   allowedFields(input,['type','branchId']);return {type:'BRANCH',branchId:uuid(input.branchId,'branch').toLowerCase()};
  }
  if(input.type==='GENERATION'){
   allowedFields(input,['type','branchId','generation']);
   if(!Number.isInteger(input.generation)||input.generation<1||input.generation>100)throw new BadRequestException('Generation must be 1..100');
   return {type:'GENERATION',branchId:uuid(input.branchId,'branch').toLowerCase(),generation:input.generation};
  }
  if(input.type==='DESCENDANTS'){
   allowedFields(input,['type','ancestorPersonId']);return {type:'DESCENDANTS',ancestorPersonId:uuid(input.ancestorPersonId,'ancestor').toLowerCase()};
  }
  throw new BadRequestException('Choose branch, generation or verified descendants; authority-defined groups are unavailable');
 }
 private async member(userId:string,tx:any,audienceScope?:string){
  const u=(await tx.query(`SELECT u.id,${accountPersonSql('u')} AS person_id,p.id AS linked_person_id,p.is_archived AS linked_person_archived,
   p.is_claimed AS linked_person_claimed,p.claimed_user_id AS linked_person_claimed_user_id,
   ${selectedAccountRolesSql('u.id') ?? 'ARRAY(SELECT role FROM user_roles WHERE user_id=u.id ORDER BY role,branch_id)'} roles,
   ARRAY(SELECT role||':'||COALESCE(branch_id::text,'') FROM user_roles WHERE user_id=u.id${selectedRoleSql('user_roles')} ORDER BY role,branch_id) role_assignments
   FROM user_accounts u LEFT JOIN persons p ON p.id=${accountPersonSql('u')}
   WHERE u.id=$1 AND u.is_active=TRUE AND ${verifiedCalendarIdentity()} AND u.is_suspended=FALSE AND u.deleted_at IS NULL`,[userId])).rows[0];
  if(!u)throw new ForbiddenException('Verified membership required');
  if(audienceScope!==undefined){
   assertOrganizerLinkedForFamilyScope(audienceScope,true,{
    accountId:u.id,personId:u.linked_person_id??null,personArchived:u.linked_person_archived??null,
    personClaimed:u.linked_person_claimed??null,personClaimedUserId:u.linked_person_claimed_user_id??null,
   });
  }
  if(!u.roles.some((r:string)=>!['GUEST','REGISTERED_USER'].includes(r)))throw new ForbiddenException('Verified membership required');return u;
 }
 private async hasScope(userId:string,branchId:string|null,tx:PresetQueryExecutor):Promise<boolean>{
  if(branchId&&!(await tx.query('SELECT 1 FROM branches WHERE id=$1',[branchId])).rows.length)return false;
  return (await tx.query(`SELECT 1 FROM user_roles r WHERE r.user_id=$1${selectedRoleSql('r')} AND
   (r.role IN ('SUPER_ADMIN','CENTRAL_ADMIN') OR (r.branch_id=$2 AND r.role NOT IN ('GUEST','REGISTERED_USER'))) LIMIT 1`,[userId,branchId])).rows.length>0;
 }
 private async scope(userId:string,branchId:string|null,tx:any){
  if(!(await this.hasScope(userId,branchId,tx)))throw new ForbiddenException('Selection is outside current branch membership');
 }
 private viewer(userId:string,personId:string|null,roles:string[],tx:PresetQueryExecutor):Promise<ViewerContext>{
  return this.circles.withCircles(buildViewerContext(userId,personId,roles),tx as PoolClient);
 }
 /** Same decision as profile, search and tree. Close-family-only records may be invited only by close family (no admin bypass). */
 private listed<T extends InvitableRow>(nodes:T[],viewer:ViewerContext):T[]{
  return nodes.filter(p=>p.profile_visibility==='IMMEDIATE_FAMILY'
   ?this.privacy.circleOf(viewer,p.id)==='CLOSE'
   :this.privacy.isRecordVisible({...p,branch_id:p.branch_id??undefined,claimed_user_id:p.claimed_user_id??undefined},viewer)
    &&!this.privacy.isNameOnly(viewer,p.id,p.branch_id??undefined));
 }
 /** The people an organizer may pick by name. */
 async invitable<T extends InvitableRow>(organizer:{userId:string;personId:string|null;roles:string[]},people:T[],tx:PresetQueryExecutor):Promise<T[]>{
  return people.length?this.listed(people,await this.viewer(organizer.userId,organizer.personId,organizer.roles,tx)):[];
 }
 /** Whose name this viewer may read (for "Invited by"): the profile's own rule, name-only people included. */
 async namesShownTo(viewer:{userId:string;personId:string|null;roles:string[]},personIds:string[],tx:PresetQueryExecutor):Promise<Set<string>>{
  if(!personIds.length)return new Set();
  const seen=await this.viewer(viewer.userId,viewer.personId,viewer.roles,tx);
  const rows=(await tx.query(nameSubjectsSql('$1::uuid[]'),[personIds])).rows as unknown as InvitableRow[];
  return this.namesShownIn(seen,rows);
 }
 /** Pure half of namesShownTo, shared by the batched calendar projection. */
 namesShownIn(seen:ViewerContext,rows:ReadonlyArray<InvitableRow>):Set<string>{
  return new Set(rows.filter(p=>this.privacy.isRecordVisible({...p,branch_id:p.branch_id??undefined,claimed_user_id:p.claimed_user_id??undefined},seen)).map(p=>p.id));
 }
 /** The same decision as SQL, for a query that has a row limit. */
 async invitableSql(organizer:{userId:string;personId:string|null;roles:string[]},params:unknown[],tx:PresetQueryExecutor):Promise<string>{
  return organizerSeesSql(await this.viewer(organizer.userId,organizer.personId,organizer.roles,tx),params);
 }
 private async context(tx:any){return (await tx.query("SELECT txid_current_snapshot()::text AS snapshot,clock_timestamp() AS captured_at")).rows[0];}
 /** A record merged into another since it was chosen is the record that stayed, so who was left out stays out. */
 private async followMerges(selection:GenealogyAudienceSelection,tx:PoolClient):Promise<GenealogyAudienceSelection>{
  const lists=['personIds','includePersonIds','excludePersonIds'] as const,singles=['ancestorPersonId','partnerAPersonId','partnerBPersonId'] as const;
  const chosen=selection as unknown as Record<string,string|string[]|undefined>;
  const stayed=await survivorsOf(tx,[...lists,...singles].flatMap(key=>chosen[key]??[]));
  if(!stayed.size)return selection;
  const now=(id:string)=>stayed.get(id)??id,next={...chosen};
  for(const key of singles)if(chosen[key])next[key]=now(chosen[key] as string);
  for(const key of lists)if(chosen[key])next[key]=[...new Set((chosen[key] as string[]).map(now))].sort();
  return next as unknown as GenealogyAudienceSelection;
 }
 /** The audience, without anybody a private family branch hides from the organizer (branch-wall.ts). */
 async resolve(userId:string,selection:GenealogyAudienceSelection,audienceScope:string,branchId:string|null,tx:Parameters<typeof branchHidden>[0]){
  const resolved=await this.resolveEveryone(userId,selection,audienceScope,branchId,tx);
  const behind=await branchHidden(tx,userId);
  if(!behind.persons.length)return resolved;
  const hidden=new Set(behind.persons),shown=(id:string)=>!hidden.has(id);
  const basis=resolved.basis as unknown as AudienceBasis;
  const kept={...basis,
   nodes:basis.nodes.filter(n=>shown(n.id)),
   edges:basis.edges.filter(e=>Object.values(e).every(v=>typeof v!=='string'||shown(v))),
   recipients:basis.recipients.filter(r=>shown(r.personId))};
  return {...resolved,basis:kept,fingerprint:createHash('sha256').update(JSON.stringify(kept)).digest('hex'),
   recipients:(resolved.recipients as Array<{personId:string}>).filter(r=>shown(r.personId)) as typeof resolved.recipients,
   unclaimedPersonIds:(resolved.unclaimedPersonIds as string[]).filter(shown)};
 }
 private async resolveEveryone(userId:string,selection:GenealogyAudienceSelection,audienceScope:string,branchId:string|null,tx:any){
  selection=await this.followMerges(selection,tx);
  const actor=await this.member(userId,tx,audienceScope);
  const policy=await this.settings.calendarPolicy(tx);
  if(!Object.values(EventAudienceScope).includes(audienceScope as EventAudienceScope))throw new BadRequestException('Invalid event audience');
  if(branchId)uuid(branchId,'branch');
  if(audienceScope==='BRANCH'){
   if(!branchId)throw new BadRequestException('Branch visibility requires a branch');await this.scope(userId,branchId,tx);
  }
  if(selection.type==='DEFAULT'||selection.type==='BOTH_FAMILIES'||selection.type==='PEOPLE'){
   return this.resolvePreset(userId,actor,selection,audienceScope,branchId,policy,tx);
  }
  let nodes:any[],edges:any[]=[];
  const viewer=await this.viewer(userId,actor.person_id,actor.roles,tx);
  if(selection.type==='DESCENDANTS'){
   // A hidden ancestor is refused like an unknown id, before their branch or anyone below them is looked at.
   const [root]=this.listed((await tx.query(`SELECT p.id,p.branch_id,p.profile_visibility,p.is_minor_protected,p.is_archived FROM persons p WHERE p.id=$1 AND ${visible()}`,[selection.ancestorPersonId])).rows as InvitableRow[],viewer);
   if(!root)throw new ForbiddenException('Ancestor is unavailable');await this.scope(userId,root.branch_id,tx);
   // UNION deduplicates nodes and terminates cycles. No path-based exponential expansion.
   const walked:unknown[]=[root.id,policy.maxPersons+1];
   nodes=(await tx.query(`WITH RECURSIVE walk(id) AS (
    SELECT p.id FROM persons p WHERE p.id=$1 AND ${visible()}
    UNION SELECT p.id FROM walk w CROSS JOIN LATERAL (SELECT child_id FROM parent_links WHERE parent_id=w.id AND confidence='VERIFIED' AND parent_type IN ('BIOLOGICAL','ADOPTIVE') OFFSET 0) l
     CROSS JOIN LATERAL (SELECT * FROM persons p WHERE p.id=l.child_id AND ${visible()} OFFSET 0) p)
    SELECT p.id,p.version,p.branch_id,p.generation,p.profile_visibility,p.is_minor_protected,p.is_archived FROM walk w JOIN persons p ON p.id=w.id WHERE ${organizerSeesSql(viewer,walked)} LIMIT $2`,walked)).rows;
   nodes=this.listed(nodes,viewer);
   if(nodes.length>policy.maxPersons)throw new BadRequestException(`Selection exceeds ${policy.maxPersons} visible Persons; select a narrower audience`);
   const ids=nodes.map(p=>p.id);
   edges=(await tx.query(`SELECT id,parent_id,child_id,parent_type,confidence FROM parent_links
    WHERE confidence='VERIFIED' AND parent_type IN ('BIOLOGICAL','ADOPTIVE') AND parent_id=ANY($1::uuid[]) AND child_id=ANY($1::uuid[]) ORDER BY id LIMIT $2`,[ids,policy.maxEdges+1])).rows;
   if(edges.length>policy.maxEdges)throw new BadRequestException('Selection graph is too large; select a narrower audience');
  }else{
   await this.scope(userId,selection.branchId,tx);
   const chosen:unknown[]=[selection.branchId,selection.type==='GENERATION'?selection.generation:null,policy.maxPersons+1];
   nodes=(await tx.query(`SELECT p.id,p.version,p.branch_id,p.generation,p.profile_visibility,p.is_minor_protected,p.is_archived FROM persons p WHERE ${visible()}
    AND p.branch_id=$1 AND ($2::int IS NULL OR p.generation=$2) AND ${organizerSeesSql(viewer,chosen)} ORDER BY p.id LIMIT $3`,chosen)).rows;
   nodes=this.listed(nodes,viewer);
   if(nodes.length>policy.maxPersons)throw new BadRequestException(`Selection exceeds ${policy.maxPersons} visible Persons; select a narrower audience`);
  }
  nodes.sort((a,b)=>a.id.localeCompare(b.id));
  const recipientNodes=nodes.filter(p=>selection.type!=='DESCENDANTS'||p.id!==selection.ancestorPersonId).map(p=>p.id);
  const recipients=(await tx.query(`SELECT u.id AS "userId",p.id AS "personId",COALESCE(n.full_name,'Member') AS name,
   ARRAY(SELECT r.role||':'||COALESCE(r.branch_id::text,'') FROM user_roles r WHERE r.user_id=u.id ORDER BY r.role,r.branch_id) AS roles
   FROM user_accounts u JOIN persons p ON p.id=${accountPersonSql('u')}
   LEFT JOIN LATERAL(SELECT full_name FROM person_names WHERE person_id=p.id ORDER BY is_primary DESC,id LIMIT 1)n ON TRUE
   WHERE p.id=ANY($1::uuid[]) AND ${visible()} AND p.is_claimed=TRUE AND p.claimed_user_id=u.id
    AND u.is_active=TRUE AND ${verifiedCalendarIdentity()} AND u.is_suspended=FALSE AND u.deleted_at IS NULL
    AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))
    AND ($2::text<>'BRANCH' OR EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.branch_id=$3 AND r.role NOT IN ('GUEST','REGISTERED_USER')))
    AND ($4::uuid IS NULL OR EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND (r.branch_id=$4 OR r.role IN ('SUPER_ADMIN','CENTRAL_ADMIN')) AND r.role NOT IN ('GUEST','REGISTERED_USER')))
   ORDER BY u.id LIMIT $5`,[recipientNodes,audienceScope,branchId,selection.type==='DESCENDANTS'?null:selection.branchId,policy.maxInvitees+1])).rows;
  if(recipients.length>policy.maxInvitees)throw new BadRequestException(`Audience exceeds ${policy.maxInvitees} eligible accounts; select a narrower audience`);
  const unclaimedPersonIds=(await tx.query(
   `SELECT p.id FROM persons p
    WHERE p.id=ANY($1::uuid[]) AND ${visible()} AND p.living_status<>'DECEASED'
     AND p.is_claimed=FALSE AND p.claimed_user_id IS NULL
     AND NOT EXISTS(SELECT 1 FROM user_accounts ua WHERE ${accountPersonSql('ua')}=p.id)
    ORDER BY p.id`,
   [recipientNodes],
  )).rows.map((r:{id:string})=>r.id);
  const basis={policyVersion:1,settings:policy,actorAuthority:{userId,roles:actor.role_assignments},selection,audienceScope,branchId,nodes,edges,recipients:recipients.map(({userId,personId,roles})=>({userId,personId,roles}))};
  const fingerprint=createHash('sha256').update(JSON.stringify(basis)).digest('hex');
  return {basis,fingerprint,policy,recipients:recipients.map(({roles:_roles,...rest})=>rest),unclaimedPersonIds};
 }
 private async resolvePreset(
  userId:string,
  actor:{person_id:string|null;linked_person_id:string|null;roles:string[];role_assignments:string[]},
  selection:Extract<GenealogyAudienceSelection,{type:'DEFAULT'|'BOTH_FAMILIES'|'PEOPLE'}>,
  audienceScope:string,
  branchId:string|null,
  policy:{maxInvitees:number;maxPersons:number;maxEdges:number;previewTtlMinutes:number;versions:Record<string,number>},
  tx:PresetQueryExecutor,
 ){
  const actorPersonId=actor.linked_person_id;
  if(!actorPersonId)throw new ForbiddenException('Linked person required for family audience preset');
  const viewer=await this.viewer(userId,actorPersonId,actor.roles,tx);
  const basisMap=new Map<string,PresetPersonRow>();
  let partnerAPersonIds=new Set<string>();
  let partnerBPersonIds=new Set<string>();

  if(selection.type==='DEFAULT'){
   const sub=await resolveDefaultFamilySubgraph({tx,anchorPersonId:actorPersonId,actorPersonId,visibleSql:visible(),maxPersons:policy.maxPersons,privacy:this.privacy,viewer});
   for(const n of sub.basisNodes)basisMap.set(n.id,n);
   partnerAPersonIds=sub.memberPersonIds;
  }else if(selection.type==='BOTH_FAMILIES'){
   const partnerAId=selection.partnerAPersonId??actorPersonId;
   const partnerBId=selection.partnerBPersonId??null;
   const subA=await resolveDefaultFamilySubgraph({tx,anchorPersonId:partnerAId,actorPersonId,visibleSql:visible(),maxPersons:policy.maxPersons,privacy:this.privacy,viewer});
   const subB=partnerBId?await resolveDefaultFamilySubgraph({tx,anchorPersonId:partnerBId,actorPersonId,visibleSql:visible(),maxPersons:policy.maxPersons,privacy:this.privacy,viewer}):null;
   if(partnerAId!==actorPersonId&&partnerBId!==actorPersonId){
    const allowedA=await this.hasScope(userId,subA.anchor.branch_id,tx);
    const allowedB=subB?await this.hasScope(userId,subB.anchor.branch_id,tx):false;
    if(!allowedA&&!allowedB)throw new ForbiddenException('Selection is outside current branch membership');
   }
   for(const n of subA.basisNodes)basisMap.set(n.id,n);
   if(subB)for(const n of subB.basisNodes)basisMap.set(n.id,n);
   if(basisMap.size>policy.maxPersons)throw new BadRequestException(`Selection exceeds ${policy.maxPersons} visible Persons; select a narrower audience`);
   partnerAPersonIds=subA.memberPersonIds;
   partnerBPersonIds=subB?.memberPersonIds??new Set<string>();
  }

  // Hand-picked people pass exactly the same visibility checks as a preset's custom include.
  const includePersonIds=(selection.type==='PEOPLE'?selection.personIds:selection.includePersonIds)??[];
  if(includePersonIds.length>0){
   const incRows=(await tx.query<PresetPersonRow>(
    `SELECT p.id,p.version,p.branch_id,p.generation,p.profile_visibility,p.is_minor_protected,p.is_archived,p.claimed_user_id
     FROM persons p WHERE p.id=ANY($1::uuid[]) AND ${visible()}`,[includePersonIds])).rows;
   const visibleInc=this.listed(incRows,viewer);
   // Picked people are checked in preview(): one relative who later hides must not cancel everyone else's invitation.
   if(selection.type!=='PEOPLE'&&visibleInc.length!==includePersonIds.length)throw new ForbiddenException('One or more selected persons are unavailable');
   for(const n of visibleInc)basisMap.set(n.id,n);
   if(basisMap.size>policy.maxPersons)throw new BadRequestException(`Selection exceeds ${policy.maxPersons} visible Persons; select a narrower audience`);
  }

  const excludePersonSet=new Set<string>(selection.type==='PEOPLE'?[]:selection.excludePersonIds??[]);
  const excludeUserSet=new Set<string>(selection.type==='PEOPLE'?[]:selection.excludeUserIds??[]);

  const candidatePersonIds=new Set<string>([...partnerAPersonIds,...partnerBPersonIds,...includePersonIds.filter(id=>basisMap.has(id))]);
  candidatePersonIds.delete(actorPersonId);
  for(const exId of excludePersonSet)candidatePersonIds.delete(exId);
  const recipientPersonIdList=[...candidatePersonIds].sort();

  const personRecipients=recipientPersonIdList.length>0
   ?(await tx.query<PresetRecipientRow>(
    `SELECT u.id AS "userId",p.id AS "personId",COALESCE(n.full_name,'Member') AS name,
      ARRAY(SELECT r.role||':'||COALESCE(r.branch_id::text,'') FROM user_roles r WHERE r.user_id=u.id ORDER BY r.role,r.branch_id) AS roles
     FROM user_accounts u JOIN persons p ON p.id=${accountPersonSql('u')}
     LEFT JOIN LATERAL(SELECT full_name FROM person_names WHERE person_id=p.id ORDER BY is_primary DESC,id LIMIT 1)n ON TRUE
     WHERE p.id=ANY($1::uuid[]) AND ${visible()} AND p.living_status<>'DECEASED' AND p.is_claimed=TRUE AND p.claimed_user_id=u.id
      AND u.is_active=TRUE AND ${verifiedCalendarIdentity('u')} AND u.is_suspended=FALSE AND u.deleted_at IS NULL
      AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER'))
      AND ($2::text<>'BRANCH' OR EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.branch_id=$3 AND r.role NOT IN ('GUEST','REGISTERED_USER')))
     ORDER BY u.id LIMIT $4`,[recipientPersonIdList,audienceScope,branchId,policy.maxInvitees+1])).rows
   :[];

  const includeUserIds=selection.type==='PEOPLE'?[]:selection.includeUserIds??[];
  interface IncludedUserRow extends PresetRecipientRow {
   p_id:string|null;p_branch_id:string|null;p_profile_visibility:PrivacyVisibility|null;p_is_archived:boolean|null;p_claimed_user_id:string|null;
  }
  const includedUserRows=includeUserIds.length>0
   ?(await tx.query<IncludedUserRow>(
    `SELECT u.id AS "userId",${accountPersonSql('u')} AS "personId",COALESCE(n.full_name,'Member') AS name,
      ARRAY(SELECT r.role||':'||COALESCE(r.branch_id::text,'') FROM user_roles r WHERE r.user_id=u.id ORDER BY r.role,r.branch_id) AS roles,
      p.id AS p_id,p.branch_id AS p_branch_id,p.profile_visibility AS p_profile_visibility,p.is_archived AS p_is_archived,p.claimed_user_id AS p_claimed_user_id
     FROM user_accounts u LEFT JOIN persons p ON p.id=${accountPersonSql('u')}
     LEFT JOIN LATERAL(SELECT full_name FROM person_names WHERE person_id=p.id ORDER BY is_primary DESC,id LIMIT 1)n ON TRUE
     WHERE u.id=ANY($1::uuid[]) AND u.is_active=TRUE AND ${verifiedCalendarIdentity('u')} AND u.is_suspended=FALSE AND u.deleted_at IS NULL
      AND (
       (${accountPersonSql('u')} IS NOT NULL AND ${visible()} AND p.living_status<>'DECEASED' AND p.is_claimed=TRUE AND p.claimed_user_id=u.id
        AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role NOT IN ('GUEST','REGISTERED_USER')))
       OR (${accountPersonSql('u')} IS NULL AND EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.role<>'GUEST'))
      )
      AND ($2::text<>'BRANCH' OR EXISTS(SELECT 1 FROM user_roles r WHERE r.user_id=u.id AND r.branch_id=$3 AND r.role NOT IN ('GUEST','REGISTERED_USER')))
     ORDER BY u.id`,[includeUserIds,audienceScope,branchId])).rows
     .filter(row=>row.p_id===null||this.listed([{id:row.p_id,branch_id:row.p_branch_id,profile_visibility:row.p_profile_visibility??undefined,is_archived:row.p_is_archived??undefined,claimed_user_id:row.p_claimed_user_id}],viewer).length>0)
   :[];
  if(includedUserRows.length!==includeUserIds.length)throw new ForbiddenException('One or more selected invitees are unavailable in this scope');

  const recipientMap=new Map<string,PresetRecipientRow>();
  for(const row of personRecipients){
   if(row.userId!==userId&&!excludeUserSet.has(row.userId))recipientMap.set(row.userId,row);
  }
  for(const row of includedUserRows){
   if(row.userId!==userId&&!excludeUserSet.has(row.userId)){
    recipientMap.set(row.userId,{userId:row.userId,personId:row.personId,name:row.name,roles:row.roles});
   }
  }
  const recipients=[...recipientMap.values()].sort((a,b)=>a.userId.localeCompare(b.userId));
  if(recipients.length>policy.maxInvitees)throw new BadRequestException(`Audience exceeds ${policy.maxInvitees} eligible accounts; select a narrower audience`);

  const unclaimedPersonIds=recipientPersonIdList.length>0
   ?(await tx.query<{id:string}>(
    `SELECT p.id FROM persons p
     WHERE p.id=ANY($1::uuid[]) AND ${visible()} AND p.living_status<>'DECEASED'
      AND p.is_claimed=FALSE AND p.claimed_user_id IS NULL
      AND NOT EXISTS(SELECT 1 FROM user_accounts ua WHERE ${accountPersonSql('ua')}=p.id)
     ORDER BY p.id`,[recipientPersonIdList])).rows.map(r=>r.id)
   :[];

  const nodes:PresetBasisNode[]=[...basisMap.values()].map(stripClaimedUserForBasis).sort((a,b)=>a.id.localeCompare(b.id));
  const nodeIds=nodes.map(n=>n.id);
  const parentEdges=nodeIds.length>0
   ?(await tx.query<Omit<PresetBasisEdge,'kind'>>(
    `SELECT id,parent_id,child_id,parent_type,confidence FROM parent_links
     WHERE confidence='VERIFIED' AND parent_type IN ('BIOLOGICAL','ADOPTIVE')
      AND parent_id=ANY($1::uuid[]) AND child_id=ANY($1::uuid[]) ORDER BY id LIMIT $2`,[nodeIds,policy.maxEdges+1])).rows
     .map(e=>({kind:'parent_of' as const,...e}))
   :[];
  const spouseEdges=nodeIds.length>0
   ?(await tx.query<Omit<PresetBasisEdge,'kind'>>(
    `SELECT id,person_id,spouse_id,status,confidence FROM spouse_links
     WHERE confidence='VERIFIED' AND (status IS NULL OR status<>'CANCELLED')
      AND person_id=ANY($1::uuid[]) AND spouse_id=ANY($1::uuid[]) ORDER BY id LIMIT $2`,[nodeIds,policy.maxEdges+1])).rows
     .map(e=>({kind:'union_with' as const,...e}))
   :[];
  const edges:PresetBasisEdge[]=[...parentEdges,...spouseEdges];
  if(edges.length>policy.maxEdges)throw new BadRequestException('Selection graph is too large; select a narrower audience');

  const publicRecipients=recipients.map(({roles:_roles,...rest})=>rest);
  const groups=selection.type==='BOTH_FAMILIES'
   ?[
     buildAudienceGroup({key:'partner_a',label:"Partner A's family",groupPersonIds:partnerAPersonIds,groupUserIds:new Set<string>(),allRecipients:publicRecipients,allUnclaimedPersonIds:unclaimedPersonIds}),
     ...(selection.partnerBPersonId?[buildAudienceGroup({key:'partner_b',label:"Partner B's family",groupPersonIds:partnerBPersonIds,groupUserIds:new Set<string>(),allRecipients:publicRecipients,allUnclaimedPersonIds:unclaimedPersonIds})]:[]),
     ...(includePersonIds.length>0||includeUserIds.length>0?[buildAudienceGroup({key:'custom_include',label:'Custom include',groupPersonIds:new Set(includePersonIds),groupUserIds:new Set(includeUserIds),allRecipients:publicRecipients,allUnclaimedPersonIds:unclaimedPersonIds})]:[]),
    ]
   :undefined;

  const basis={policyVersion:1,settings:policy,actorAuthority:{userId,roles:actor.role_assignments},anchorPersonId:actorPersonId,selection,audienceScope,branchId,nodes,edges,recipients:recipients.map(({userId:uId,personId,roles})=>({userId:uId,personId,roles}))};
  const fingerprint=createHash('sha256').update(JSON.stringify(basis)).digest('hex');
  return {basis,fingerprint,policy,recipients:publicRecipients,unclaimedPersonIds,groups};
 }
 async preview(userId:string,body:any){
  allowedFields(body,['audienceSelection','audienceScope','branchId']);
  const selection=this.selection(body.audienceSelection),scope=body.audienceScope??'INVITED_ONLY',branch=body.branchId===undefined||body.branchId===null?null:uuid(body.branchId,'branch').toLowerCase();
  return this.db.transaction(async tx=>{
   await tx.query('SET TRANSACTION ISOLATION LEVEL SERIALIZABLE');await tx.query("SET LOCAL statement_timeout='5s'");
   // Serialize per-account preview creation to enforce the durable active-preview bound.
   await tx.query('SELECT id FROM user_accounts WHERE id=$1 FOR UPDATE',[userId]);
   if(Number((await tx.query('SELECT count(*) FROM calendar_audience_previews WHERE actor_id=$1 AND consumed_at IS NULL AND expires_at>NOW()',[userId])).rows[0].count)>=20)
    throw new BadRequestException('Too many active previews; wait for an earlier preview to expire');
   const resolved=await this.resolve(userId,selection,scope,branch,tx);
   if(selection.type==='PEOPLE'&&resolved.basis.nodes.length!==selection.personIds.length)throw new ForbiddenException('One or more selected persons are unavailable');
   const row=(await tx.query(`INSERT INTO calendar_audience_previews(actor_id,selection,audience_scope,branch_id,basis,fingerprint,preview_context,expires_at)
    VALUES($1,$2,$3,$4,$5,$6,$7,clock_timestamp()+($8::int*INTERVAL '1 minute')) RETURNING id,expires_at`,[userId,JSON.stringify(selection),scope,branch,JSON.stringify(resolved.basis),resolved.fingerprint,JSON.stringify(await this.context(tx)),resolved.policy.previewTtlMinutes])).rows[0];
   await this.audit.recordAuditIntent({action:'CALENDAR_AUDIENCE_PREVIEWED',entityType:'CALENDAR_AUDIENCE',entityId:row.id,actorId:userId,newValue:{type:selection.type,recipientCount:resolved.recipients.length,unclaimedPersonCount:resolved.unclaimedPersonIds.length}},tx);
   const unclaimedCount=resolved.unclaimedPersonIds.length;
   const groups='groups' in resolved&&resolved.groups?{groups:resolved.groups}:{};
   return {previewId:row.id,expiresAt:row.expires_at,selection,recipientCount:resolved.recipients.length,recipients:resolved.recipients,unclaimedPersonCount:unclaimedCount,unclaimedPersonIds:resolved.unclaimedPersonIds,relativesWithoutAppLabel:formatRelativesWithoutAppLabel(unclaimedCount),...groups};
  }).catch((error:any)=>{if(error.code==='40001'||error.code==='40P01')throw new ConflictException('Concurrent selection change; preview again');throw error;});
 }
 async confirm(userId:string,body:any,tx:any){
  const id=uuid(body.audiencePreviewId,'audience preview'),selection=this.selection(body.audienceSelection);
  const row=(await tx.query('SELECT *,expires_at>clock_timestamp() AS unexpired FROM calendar_audience_previews WHERE id=$1 AND actor_id=$2 FOR UPDATE',[id,userId])).rows[0];
  if(!row||row.consumed_at||!row.unexpired)throw new ConflictException('Audience preview unavailable or expired; preview again');
  const scope=body.audienceScope??'INVITED_ONLY',branch=body.branchId===undefined||body.branchId===null?null:uuid(body.branchId,'branch').toLowerCase();
  if(JSON.stringify(this.selection(row.selection))!==JSON.stringify(selection))throw new ConflictException('Audience selection changed; preview again');
  const resolved=await this.resolve(userId,selection,scope,branch,tx);
  if(resolved.fingerprint!==row.fingerprint)throw new ConflictException('Genealogy or recipient eligibility changed; preview again');
  if(!resolved.recipients.length&&!resolved.unclaimedPersonIds.length)throw new BadRequestException('No eligible invitees in this audience');
  return {id,selection,recipients:resolved.recipients,unclaimedPersonIds:resolved.unclaimedPersonIds,context:await this.context(tx)};
 }
 /**
  * A stored basis for the guests an event has now, in the name of whoever chose the audience. Null
  * when it cannot be built (for example the chooser is no longer a member): the list is then fixed.
  */
 async rememberPeople(event:{id:string;version:number;audience_scope:string;audience_preview_id:string|null},personIds:string[],tx:PoolClient):Promise<string|null>{
  const before=(await tx.query('SELECT actor_id FROM calendar_audience_previews WHERE id=$1',[event.audience_preview_id])).rows[0];
  if(!before||personIds.length>200)return null;
  const selection={type:'PEOPLE' as const,personIds};
  let resolved;
  await tx.query('SAVEPOINT remember_guests');
  try{resolved=await this.resolve(before.actor_id,selection,event.audience_scope,null,tx);}
  catch(error){
   if(!(error instanceof ForbiddenException)&&!(error instanceof BadRequestException))throw error;
   await tx.query('ROLLBACK TO SAVEPOINT remember_guests');return null;
  }
  const context=JSON.stringify(await this.context(tx));
  return (await tx.query(`INSERT INTO calendar_audience_previews(actor_id,selection,audience_scope,branch_id,basis,fingerprint,preview_context,expires_at,event_id,event_version,consumed_at,send_context)
   VALUES($1,$2,$3,NULL,$4,$5,$6,clock_timestamp()+INTERVAL '1 minute',$7,$8,clock_timestamp(),$6) RETURNING id`,
   [before.actor_id,JSON.stringify(selection),event.audience_scope,JSON.stringify(resolved.basis),resolved.fingerprint,context,event.id,event.version])).rows[0].id;
 }
 async recordGuestChange(userId:string,event:{id:string;version:number},added:number,removed:number,tx:PoolClient){
  await this.audit.recordAuditIntent({action:'CALENDAR_EVENT_GUESTS_CHANGED',entityType:'CALENDAR_EVENT',entityId:event.id,actorId:userId,newValue:{eventVersion:event.version,added,removed}},tx);
 }
 async recordHistoryRead(userId:string,event:any,tx:any){
  await this.audit.recordAuditIntent({action:'CALENDAR_AUDIENCE_HISTORY_READ',entityType:'CALENDAR_EVENT',entityId:event.id,actorId:userId,newValue:{eventVersion:event.version}},tx);
 }
 async historyAccess(userId:string,basis:any,tx:any,isOrganizer=false){
  await this.member(userId,tx);
  // The organizer chose this audience, so while still a member may read it back whatever branch it came from.
  if(isOrganizer)return;
  const selection=this.selection(basis.selection);
  if(selection.type==='DEFAULT'||selection.type==='BOTH_FAMILIES'||selection.type==='PEOPLE'){
   const anchorIds=[
    typeof basis.anchorPersonId==='string'?basis.anchorPersonId:null,
    selection.type==='BOTH_FAMILIES'?selection.partnerAPersonId??null:null,
    selection.type==='BOTH_FAMILIES'?selection.partnerBPersonId??null:null,
   ].filter((id):id is string=>Boolean(id));
   const nodes=(Array.isArray(basis.nodes)?basis.nodes:[]) as Array<{id:string;branch_id?:string}>;
   const branches=anchorIds.map(id=>nodes.find(p=>p.id===id)?.branch_id).filter((b):b is string=>Boolean(b));
   for(const b of branches){
    if(await this.hasScope(userId,b,tx))return;
   }
   await this.scope(userId,null,tx);return;
  }
  const branch=selection.type==='DESCENDANTS'?basis.nodes.find((p:any)=>p.id===selection.ancestorPersonId)?.branch_id:selection.branchId;
  await this.scope(userId,branch??null,tx);
 }
 async consume(confirmed:any,event:any,userId:string,tx:any){
  const consumed=await tx.query(`UPDATE calendar_audience_previews SET event_id=$2,event_version=$3,consumed_at=clock_timestamp(),send_context=$4
   WHERE id=$1 AND consumed_at IS NULL AND expires_at>clock_timestamp() RETURNING id`,[confirmed.id,event.id,event.version,JSON.stringify(confirmed.context)]);
  if(!consumed.rows.length)throw new ConflictException('Audience preview expired; preview again');
  await this.audit.recordAuditIntent({action:'CALENDAR_AUDIENCE_CONFIRMED',entityType:'CALENDAR_EVENT',entityId:event.id,actorId:userId,newValue:{eventVersion:event.version,previewId:confirmed.id,recipientCount:confirmed.recipients.length}},tx);
 }
}

/** Same record projection for named single-event and bulk calendar reads. */
export const nameSubjectsSql = (ids:string) => `SELECT id,branch_id,profile_visibility,is_minor_protected,is_archived,claimed_user_id,living_status,birth_date_ad,birth_date_bs,birth_year_bs FROM persons WHERE id=ANY(${ids})`;
