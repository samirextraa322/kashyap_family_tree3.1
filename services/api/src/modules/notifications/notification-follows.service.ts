import { accountPersonSql, selectedContentFamilySql, selectedFamilySql, selectedAccountRolesSql, selectedRoleSql } from '../../common/family/request-place';
import { BadRequestException, ForbiddenException, HttpException, Injectable, NotFoundException } from '@nestjs/common';
import { Role } from '@kashyap/contracts';
import { DatabaseService } from '../../database/database.service';
import { GenealogyService } from '../genealogy/genealogy.service';
import type { ViewerContext } from '../genealogy';
import { viewerOf } from '../genealogy/viewer-of';
import { AuthenticatedUser } from '../auth';
import { uuid, allowedFields } from '../../common/validation/request-fields';
import { member } from '../auth';
import { hiddenIds } from '../auth/family-wall';
import { connectedPeople } from '../../database/repositories/family-door';

type TargetType='PERSON'|'IMMEDIATE_FAMILY'|'BRANCH'|'GENERATION'|'RELATIONSHIP_GROUP';
const groups=['PARENTS','CHILDREN','SPOUSES','SIBLINGS'] as const;
const globalRoles=[Role.SUPER_ADMIN,Role.CENTRAL_ADMIN];
const noMember=[Role.GUEST,Role.REGISTERED_USER];
const followColumns=`id,target_type AS "targetType",person_id AS "personId",branch_id AS "branchId",
      generation,relationship_group AS "relationshipGroup",created_at AS "createdAt"`;
interface FollowRow{id:string;targetType:TargetType;personId:string|null;branchId:string|null;generation:number|null;relationshipGroup:string|null;createdAt:Date}
interface FollowerRow{userId:string;targetType:TargetType;followedId:string|null;branchId:string|null;personId:string|null;ownBranchId:string|null;
  roles:Role[]|null;roleAssignments:Array<{role:Role;branchId:string|null}>}

@Injectable()
export class NotificationFollowsService {
  constructor(private readonly db:DatabaseService,private readonly genealogy:GenealogyService){}
  private async ownedPerson(user:AuthenticatedUser):Promise<string>{
    member(user);
    const row=(await this.db.query(`SELECT ${accountPersonSql('u')} AS person_id FROM user_accounts u
      WHERE id=$1 AND is_active=TRUE AND is_suspended=FALSE AND deleted_at IS NULL`,[user.id])).rows[0];
    if(!row?.person_id)throw new ForbiddenException('A verified, linked person is required for family follows');
    return row.person_id;
  }
  /** The member with their family circles: read once, then used for every follow. */
  private viewer(user:AuthenticatedUser){
    return this.genealogy.withCircles(viewerOf(user));
  }
  /**
   * The followed people whose page the request walls refuse this member (another family, a private branch). The
   * walls look only at ids a request names, and a list names none. A connected family's way through stays open.
   */
  private async behindWalls(user:AuthenticatedUser,rows:FollowRow[]):Promise<Set<string>>{
    const followed=rows.flatMap(r=>r.targetType==='PERSON'&&r.personId?[r.personId]:[]);
    const walled=new Set(await hiddenIds(this.db,user.id,followed));
    if(walled.size)for(const id of (await connectedPeople(this.db,user.id,[...walled])).keys())walled.delete(id);
    return walled;
  }
  private async inSelectedFamily(id:string){
    if(selectedFamilySql() && !(await this.db.query(`SELECT 1 FROM persons WHERE id=$1${selectedContentFamilySql('family_id')}`,[id])).rows.length)throw new NotFoundException('Person not found');
  }
  private async visiblePerson(id:string,viewer:ViewerContext|undefined){
    if(!viewer)throw new NotFoundException('Person not found');
    await this.inSelectedFamily(id);
    await this.genealogy.getOpenPerson(id,viewer);
  }
  /** As visiblePerson, but somebody known to this reader by name only is answered too, marked `nameOnly`. */
  private async readablePerson(id:string,viewer:ViewerContext|undefined){
    if(!viewer)throw new NotFoundException('Person not found');
    await this.inSelectedFamily(id);
    return this.genealogy.getPersonById(id,viewer);
  }
  private async accessibleBranch(id:string,user:AuthenticatedUser){
    member(user);
    const branch=await this.db.query(`SELECT id FROM branches WHERE id=$1${selectedContentFamilySql('family_id')}`,[id]);
    if(!branch.rows.length)throw new NotFoundException('Branch not found');
    if(!user.roles.some(r=>globalRoles.includes(r))&&
      !user.roleAssignments.some(r=>r.branchId===id && ![Role.GUEST,Role.REGISTERED_USER].includes(r.role))&&
      !(await this.db.query(`SELECT 1 FROM user_accounts u JOIN persons p ON p.id=${accountPersonSql('u')} WHERE u.id=$1 AND p.branch_id=$2`,[user.id,id])).rows.length)
      throw new ForbiddenException('Branch membership is required for this follow');
  }
  async create(user:AuthenticatedUser,body:any){
    allowedFields(body,['targetType','personId','branchId','generation','relationshipGroup']);
    member(user);
    const type=body.targetType as TargetType;
    if(!['PERSON','IMMEDIATE_FAMILY','BRANCH','GENERATION','RELATIONSHIP_GROUP'].includes(type))
      throw new BadRequestException('Unsupported follow target');
    let person:string|null=null,branch:string|null=null,generation:number|null=null,group:string|null=null;
    if(type==='PERSON'){
      if(body.branchId!==undefined||body.generation!==undefined||body.relationshipGroup!==undefined)throw new BadRequestException('Invalid person follow fields');
      person=uuid(body.personId,'person');await this.visiblePerson(person,await this.viewer(user));
    }else if(type==='IMMEDIATE_FAMILY'||type==='RELATIONSHIP_GROUP'){
      if(body.branchId!==undefined||body.generation!==undefined||body.personId!==undefined)throw new BadRequestException('Family follows use the linked person');
      person=await this.ownedPerson(user);
      if(type==='RELATIONSHIP_GROUP'){
        if(!groups.includes(body.relationshipGroup))throw new BadRequestException('Unsupported relationship group');
        group=body.relationshipGroup;
      }else if(body.relationshipGroup!==undefined)throw new BadRequestException('Invalid family follow fields');
    }else{
      if(body.personId!==undefined||body.relationshipGroup!==undefined)throw new BadRequestException('Invalid branch follow fields');
      branch=uuid(body.branchId,'branch');await this.accessibleBranch(branch,user);
      if(type==='GENERATION'){
        if(!Number.isInteger(body.generation)||body.generation<1||body.generation>100)throw new BadRequestException('Invalid generation');
        generation=body.generation;
      }else if(body.generation!==undefined)throw new BadRequestException('Invalid branch follow fields');
    }
    const key=[person??branch,generation,group].filter(x=>x!==null).join(':');
    return (await this.db.query(`INSERT INTO notification_follows(user_id,target_type,target_key,person_id,branch_id,generation,relationship_group,family_id)
      VALUES($1,$2,$3,$4,$5,$6,$7,COALESCE((SELECT family_id FROM persons WHERE id=$4),(SELECT family_id FROM branches WHERE id=$5))) ON CONFLICT(user_id,target_type,target_key)
      DO UPDATE SET target_key=EXCLUDED.target_key,family_id=EXCLUDED.family_id
      RETURNING id,target_type AS "targetType",person_id AS "personId",branch_id AS "branchId",
        generation,relationship_group AS "relationshipGroup",created_at AS "createdAt"`,
      [user.id,type,key,person,branch,generation,group])).rows[0];
  }
  /** The answer for a caller that sends no paging parameter (the phone app): the newest 200 that still apply. */
  async list(user:AuthenticatedUser){
    member(user);
    const rows=(await this.db.query<FollowRow>(`SELECT ${followColumns}
      FROM notification_follows WHERE user_id=$1${selectedContentFamilySql('family_id')} ORDER BY created_at DESC,id DESC LIMIT 200`,[user.id])).rows;
    const viewer=rows.some(r=>r.targetType==='PERSON')?await this.viewer(user):undefined;
    const walled=await this.behindWalls(user,rows);
    const result=[];
    for(const row of rows){
      try{
        if(row.targetType==='PERSON'){
          if(walled.has(row.personId!))continue;
          await this.visiblePerson(row.personId!,viewer);
        }else if(row.targetType==='IMMEDIATE_FAMILY'||row.targetType==='RELATIONSHIP_GROUP'){
          if(row.personId!==await this.ownedPerson(user))continue;
        }else await this.accessibleBranch(row.branchId!,user);
        result.push(row);
      }catch{ /* A revoked scope no longer appears in the member list. */ }
    }
    return result;
  }
  /**
   * Every follow, a page at a time, so each can be ended. A follow that does not apply now is listed too
   * (`active: false`) without the id of what was followed. A name is sent only if the reader may see it.
   */
  async page(user:AuthenticatedUser,limitRaw?:string,cursor?:string){
    member(user);
    const limit=limitRaw===undefined?50:Number(limitRaw);
    if(!Number.isInteger(limit)||limit<1||limit>50)throw new BadRequestException('limit must be 1..50');
    let before:[string|null,string|null]=[null,null];
    if(cursor!==undefined){
      const [at,id,...rest]=String(cursor).split('|');
      if(rest.length||!/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z$/.test(at)||Number.isNaN(Date.parse(at)))throw new BadRequestException('Invalid follow cursor');
      before=[at,uuid(id,'follow cursor')];
    }
    const rows=(await this.db.query<FollowRow&{at:string}>(`SELECT ${followColumns},
        to_char(created_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"') AS at
      FROM notification_follows WHERE user_id=$1${selectedContentFamilySql('family_id')}
        AND ($2::timestamptz IS NULL OR (created_at,id)<($2::timestamptz,$3::uuid))
      ORDER BY created_at DESC,id DESC LIMIT $4`,[user.id,...before,limit+1])).rows;
    const shown=rows.slice(0,limit);
    const viewer=shown.some(r=>r.targetType==='PERSON')?await this.viewer(user):undefined;
    const walled=await this.behindWalls(user,shown);
    const items=[];
    for(const {at:_at,personId,branchId,...row} of shown){
      let personName:{nepali:string;english:string}|null=null,open=false,active=false;
      try{
        if(row.targetType==='PERSON'){
          if(walled.has(personId!))throw new NotFoundException('Person not found');
          const person=await this.readablePerson(personId!,viewer);
          personName={nepali:person.primaryNameNepali,english:person.primaryNameEnglish??''};
          active=open=!person.nameOnly;
        }else if(row.targetType==='IMMEDIATE_FAMILY'||row.targetType==='RELATIONSHIP_GROUP'){
          active=personId===await this.ownedPerson(user);
        }else{await this.accessibleBranch(branchId!,user);active=true;}
      }catch(error){
        // Only a refusal means "not for this reader"; a failed read is a failed request.
        if(!(error instanceof HttpException))throw error;
      }
      items.push({...row,personId:open?personId:null,branchId:active?branchId:null,personName,active});
    }
    const last=shown[shown.length-1];
    return {items,nextCursor:rows.length>limit?`${last.at}|${last.id}`:null};
  }
  async remove(user:AuthenticatedUser,id:string){
    member(user);uuid(id,'follow');
    const row=await this.db.query(`DELETE FROM notification_follows WHERE id=$1 AND user_id=$2${selectedContentFamilySql('family_id')} RETURNING id`,[id,user.id]);
    if(!row.rows.length)throw new NotFoundException('Follow not found');
    return {removed:true};
  }
  /**
   * Who is told that this Person's record changed: everyone with a follow that covers them, that still applies and
   * who may open the Person's page now. Every follow counts, however many the follower has, and the number of
   * database reads does not grow with the number of followers.
   */
  async recipientsForPerson(personId:string):Promise<string[]>{
    const target=(await this.db.query(`SELECT id,branch_id,generation FROM persons WHERE id=$1 AND is_archived=FALSE${selectedContentFamilySql('family_id')}`,[personId])).rows[0];
    if(!target)return [];
    const account=accountPersonSql('u');
    const results=(await this.db.query<FollowerRow>(`SELECT f.user_id AS "userId",f.target_type AS "targetType",
        f.person_id AS "followedId",f.branch_id AS "branchId",${account} AS "personId",
        (SELECT own.branch_id FROM persons own WHERE own.id=${account}) AS "ownBranchId",
        ${selectedAccountRolesSql('u.id')??'ARRAY(SELECT r.role FROM user_roles r WHERE r.user_id=u.id)'} AS roles,
        (SELECT COALESCE(json_agg(json_build_object('role',r.role,'branchId',r.branch_id)),'[]'::json)
           FROM user_roles r WHERE r.user_id=u.id${selectedRoleSql('r')}) AS "roleAssignments"
      FROM notification_follows f
      JOIN user_accounts u ON u.id=f.user_id AND u.is_active=TRUE AND u.is_suspended=FALSE AND u.deleted_at IS NULL
      WHERE ${selectedFamilySql() ? `f.family_id=${selectedFamilySql()} AND` : ''} ((f.target_type='PERSON' AND f.person_id=$1)
      OR (f.target_type='BRANCH' AND f.branch_id=$2)
      OR (f.target_type='GENERATION' AND f.branch_id=$2 AND f.generation=$3)
      OR (f.target_type IN ('IMMEDIATE_FAMILY','RELATIONSHIP_GROUP') AND (
        (f.target_type='IMMEDIATE_FAMILY' AND f.person_id=$1)
        OR EXISTS(SELECT 1 FROM parent_links pl WHERE pl.confidence='VERIFIED' AND (
          (pl.parent_id=f.person_id AND pl.child_id=$1 AND (f.target_type='IMMEDIATE_FAMILY' OR f.relationship_group='CHILDREN'))
          OR (pl.child_id=f.person_id AND pl.parent_id=$1 AND (f.target_type='IMMEDIATE_FAMILY' OR f.relationship_group='PARENTS'))))
        OR EXISTS(SELECT 1 FROM spouse_links sl WHERE sl.confidence='VERIFIED' AND
          ((sl.person_id=f.person_id AND sl.spouse_id=$1) OR (sl.spouse_id=f.person_id AND sl.person_id=$1))
          AND (f.target_type='IMMEDIATE_FAMILY' OR f.relationship_group='SPOUSES'))
        OR (f.relationship_group='SIBLINGS' AND EXISTS(SELECT 1 FROM parent_links a
          JOIN parent_links b ON a.parent_id=b.parent_id WHERE a.child_id=f.person_id AND b.child_id=$1
          AND f.person_id<>$1 AND a.confidence='VERIFIED' AND b.confidence='VERIFIED'))
      )))`,[personId,target.branch_id,target.generation])).rows;
    // The same conditions list() puts on one follow, on what the statement above already read.
    const applies=(row:FollowerRow)=>{
      if(!row.roles?.some(r=>!noMember.includes(r)))return false;
      if(row.targetType==='PERSON')return true;
      if(row.targetType==='IMMEDIATE_FAMILY'||row.targetType==='RELATIONSHIP_GROUP')return !!row.personId&&row.followedId===row.personId;
      return row.roles.some(r=>globalRoles.includes(r))||row.ownBranchId===row.branchId||
        row.roleAssignments.some(a=>a.branchId===row.branchId&&!noMember.includes(a.role));
    };
    // Each follower is read by the privacy rules as their own request for the page would be.
    const followers=new Map(results.filter(applies).map(row=>[row.userId,{...viewerOf({id:row.userId,personId:row.personId??undefined,
      roles:row.roles!,roleAssignments:row.roleAssignments} as AuthenticatedUser)!,userId:row.userId}]));
    return this.genealogy.whoMayOpen(personId,[...followers.values()]);
  }
}
