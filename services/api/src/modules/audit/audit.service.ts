import { Injectable, BadRequestException, ForbiddenException } from '@nestjs/common';
import { AttentionDto, AttentionKey, Role } from '@kashyap/contracts';
import { canModerate } from '../auth';
import { DatabaseService } from '../../database/database.service';
import { AuthenticatedUser } from '../auth/decorators/current-user.decorator';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { WAITING_MARRIAGES_SQL, disputedMarriageSql } from '../../database/repositories/marriages';

@Injectable()
export class AuditService {
 constructor(private readonly db:DatabaseService){}
 private central(user:AuthenticatedUser){return user.roles.includes(Role.SUPER_ADMIN)||user.roles.includes(Role.CENTRAL_ADMIN);}
 async listAuditLogs(user:AuthenticatedUser,query:any={}){
  if(!this.central(user))throw new ForbiddenException('Central audit authority required');
  allowedFields(query,['actorId','action','entityType','entityId','from','to','cursor','limit']);
  const values:unknown[]=[];const where:string[]=[];
  const filter=(column:string,value:unknown)=>{values.push(value);where.push(`l.${column}=$${values.length}`);};
  if(query.actorId)filter('actor_id',uuid(query.actorId,'actor'));
  for(const [key,column] of [['action','action'],['entityType','entity_type'],['entityId','entity_id']])if(query[key])filter(column,textField(query[key],key,150));
  for(const [key,op] of [['from','>='],['to','<=']])if(query[key]){
   const date=new Date(query[key]);if(!Number.isFinite(date.getTime()))throw new BadRequestException('Invalid audit date');values.push(date.toISOString());where.push(`l.created_at${op}$${values.length}`);
  }
  const limit=query.limit===undefined?50:Number(query.limit);if(!Number.isInteger(limit)||limit<1||limit>100)throw new BadRequestException('Audit page size must be 1–100');
  if(query.cursor){
   if(typeof query.cursor!=='string'||query.cursor.length>500)throw new BadRequestException('Invalid audit cursor');
   let cursor:any;try{cursor=JSON.parse(Buffer.from(query.cursor,'base64url').toString());}catch{throw new BadRequestException('Invalid audit cursor');}
   if(!Array.isArray(cursor)||cursor.length!==2||!Number.isFinite(new Date(cursor[0]).getTime()))throw new BadRequestException('Invalid audit cursor');uuid(cursor[1]);
   values.push(cursor[0],cursor[1]);where.push(`(l.created_at,l.id)<($${values.length-1}::timestamptz,$${values.length}::uuid)`);
  }
  values.push(limit+1);
  // Evidence payloads, IP addresses and private messages are deliberately excluded from routine browsing.
  // Actor name and highest role are joined so Super Admin actions never appear as plain "Member".
  const rows=(await this.db.query(`SELECT l.id,l.actor_id AS "actorId",
   CASE
     WHEN l.actor_id IS NULL THEN 'SYSTEM'
     WHEN l.actor_role IN ('SUPER_ADMIN','CENTRAL_ADMIN','BRANCH_ADMIN','BRANCH_VERIFIER','COMMUNITY_MODERATOR','CULTURAL_HISTORIAN','SYSTEM') THEN l.actor_role
     ELSE COALESCE(
       (SELECT r.role FROM user_roles r WHERE r.user_id = l.actor_id
         ORDER BY array_position(ARRAY['SUPER_ADMIN','CENTRAL_ADMIN','BRANCH_ADMIN','BRANCH_VERIFIER','COMMUNITY_MODERATOR','CULTURAL_HISTORIAN','VERIFIED_MEMBER','REGISTERED_USER','GUEST']::text[], r.role) NULLS LAST
         LIMIT 1),
       l.actor_role
     )
   END AS "actorRole",
   CASE
     WHEN l.actor_id IS NULL THEN NULL
     ELSE COALESCE(
       NULLIF(BTRIM(u.unlinked_profile->'personalProfile'->>'fullName'), ''),
       pn.full_name,
       CASE WHEN e.email IS NOT NULL THEN left(e.email, LEAST(2, GREATEST(0, strpos(e.email, '@') - 1))) || '***' || substring(e.email FROM strpos(e.email, '@')) END,
       CASE WHEN u.phone_number IS NOT NULL THEN left(u.phone_number, 4) || '******' || right(u.phone_number, 2) END
     )
   END AS "actorName",
   l.action,l.entity_type AS "entityType",l.entity_id AS "entityId",
   l.prev_record_hash AS "prevRecordHash",l.current_record_hash AS "currentRecordHash",l.created_at AS "createdAt"
   FROM audit_logs l
   LEFT JOIN user_accounts u ON u.id = l.actor_id
   LEFT JOIN account_email_identities e ON e.user_id = u.id
   LEFT JOIN LATERAL (
     SELECT n.full_name FROM person_names n WHERE n.person_id = u.person_id
     ORDER BY (n.language = 'en') DESC, n.is_primary DESC, n.full_name LIMIT 1
   ) pn ON TRUE
   ${where.length?'WHERE '+where.join(' AND '):''}
   ORDER BY l.created_at DESC,l.id DESC LIMIT $${values.length}`,values)).rows;
  const more=rows.length>limit,items=rows.slice(0,limit),last=items[items.length-1];
  return {items,nextCursor:more?Buffer.from(JSON.stringify([last.createdAt,last.id])).toString('base64url'):null};
 }
 async dashboard(user:AuthenticatedUser){
  const global=this.central(user),branches=user.roleAssignments.filter(a=>a.role===Role.BRANCH_ADMIN&&a.branchId).map(a=>a.branchId!);
  if(!global&&!branches.length)throw new ForbiddenException('Administrative dashboard authority required');
  const count=(sql:string)=>this.db.query(sql,[global,branches]).then(r=>r.rows[0].count);
  const [persons,pendingClaims,pendingChanges,pendingLocations]=await Promise.all([
   count('SELECT count(*)::int AS count FROM persons WHERE NOT is_archived AND ($1 OR branch_id=ANY($2::uuid[]))'),
   count("SELECT count(*)::int AS count FROM profile_claims c JOIN persons p ON p.id=c.target_person_id WHERE c.status IN('PENDING_TIER1','PENDING_TIER2','RESUBMITTED','ESCALATED') AND ($1 OR p.branch_id=ANY($2::uuid[]))"),
   count("SELECT count(*)::int AS count FROM genealogy_change_requests c LEFT JOIN persons p ON p.id=c.target_person_id WHERE c.status IN('PENDING','RESUBMITTED','ESCALATED') AND ($1 OR p.branch_id=ANY($2::uuid[]))"),
   count("SELECT count(*)::int AS count FROM household_locations WHERE status='PENDING' AND ($1 OR branch_id=ANY($2::uuid[]))"),
  ]);
  return {scope:global?'GLOBAL':'ASSIGNED_BRANCHES',persons,pendingClaims,pendingChanges,pendingLocations,generatedAt:new Date().toISOString()};
 }

 /** What is waiting for this administrator. A queue their role may not open is left out altogether. */
 async attention(user:AuthenticatedUser):Promise<AttentionDto>{
  const branchesOf=(...roles:Role[])=>user.roleAssignments.filter(a=>roles.includes(a.role)&&a.branchId).map(a=>a.branchId as string);
  const superAdmin=user.roles.includes(Role.SUPER_ADMIN),central=this.central(user);
  const reviewer=branchesOf(Role.BRANCH_ADMIN,Role.BRANCH_VERIFIER),branchAdmin=branchesOf(Role.BRANCH_ADMIN);
  const moderatorAll=canModerate(user,undefined),moderator=branchesOf(Role.BRANCH_ADMIN,Role.COMMUNITY_MODERATOR);
  const items:AttentionDto['items']=[];
  // Every query takes $1 = sees all branches and $2 = the branches otherwise in reach.
  const add=async(key:AttentionKey,all:boolean,branches:string[],sql:string)=>{
   if(!all&&!branches.length)return;
   const result=await this.db.query(`SELECT count(*)::int AS count ${sql}`,[all,branches]);
   items.push({key,count:result.rows[0].count});
  };
  await add('claims',superAdmin,reviewer,`FROM profile_claims c JOIN persons p ON p.id=c.target_person_id
    WHERE c.status IN('PENDING_TIER1','PENDING_TIER2','RESUBMITTED','ESCALATED') AND ($1 OR p.branch_id=ANY($2::uuid[]))`);
  await add('changes',superAdmin,reviewer,`FROM genealogy_change_requests c LEFT JOIN persons p ON p.id=c.target_person_id
    WHERE c.status IN('PENDING','RESUBMITTED','ESCALATED') AND ($1 OR p.branch_id=ANY($2::uuid[]))`);
  await add('duplicates',central,reviewer,`FROM duplicate_candidates d JOIN persons a ON a.id=d.person_a_id JOIN persons b ON b.id=d.person_b_id
    WHERE d.status IN('DETECTED','UNDER_REVIEW') AND ($1 OR a.branch_id=ANY($2::uuid[]) OR b.branch_id=ANY($2::uuid[]))`);
  await add('marriages',central,reviewer,`${WAITING_MARRIAGES_SQL} AND NOT ${disputedMarriageSql('m.a_id','m.b_id')}`);
  await add('disputes',superAdmin,[],`FROM profile_claims WHERE status='DISPUTED' AND ($1 OR id=ANY($2::uuid[]))`);
  await add('posts',moderatorAll,moderator,`FROM community_posts p WHERE p.deleted_at IS NULL AND ($1 OR p.branch_id=ANY($2::uuid[]))
    AND (p.status='PENDING' OR EXISTS(SELECT 1 FROM community_reports r WHERE r.post_id=p.id AND r.status='OPEN'))`);
  await add('comments',moderatorAll,moderator,`FROM (SELECT DISTINCT r.comment_id FROM community_comment_reports r
    JOIN community_comments c ON c.id=r.comment_id JOIN community_posts p ON p.id=c.post_id
    WHERE r.status='OPEN' AND p.deleted_at IS NULL AND ($1 OR p.branch_id=ANY($2::uuid[]))) reported`);
  await add('messages',moderatorAll,[],`FROM chat_message_reports WHERE status='OPEN' AND ($1 OR id=ANY($2::uuid[]))`);
  await add('removals',central,[],`FROM person_removal_requests WHERE status IN('received','first_approved') AND ($1 OR id=ANY($2::uuid[]))`);
  await add('locations',central,branchAdmin,`FROM household_locations WHERE status='PENDING' AND ($1 OR branch_id=ANY($2::uuid[]))`);
  return {items,generatedAt:new Date().toISOString()};
 }
}
