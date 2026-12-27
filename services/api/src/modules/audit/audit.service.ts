import { branchHidden, hiddenChangeSql } from '../../database/repositories/branch-wall';
import { hiddenIds } from '../auth';
import { administeredFamilies } from '../../common/authority/may-administer';
import { inFamilySql, reportedInFamiliesSql, requestFamilySql, sharesFamilySql, FIRST_FAMILY_ID } from '../../database/repositories/families';
import { Injectable, BadRequestException, ForbiddenException } from '@nestjs/common';
import { AttentionDto, AttentionKey, Role } from '@kashyap/contracts';
import { canModerate } from '../auth';
import { DatabaseService } from '../../database/database.service';
import { AuthenticatedUser } from '../auth/decorators/current-user.decorator';
import { allowedFields, textField, uuid } from '../../common/validation/request-fields';
import { WAITING_MARRIAGES_SQL, disputedMarriageSql } from '../../database/repositories/marriages';

const UUID_ONLY=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** In a count's own query: the hidden people are $4 and their accounts $5. */
const shown=(person:string)=>`NOT COALESCE(${person}=ANY($4::uuid[]),FALSE)`;
const from=(account:string)=>`NOT COALESCE(${account}=ANY($5::uuid[]),FALSE)`;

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
  // The name is looked up now. The role stays as recorded: today's role would rewrite what happened then.
  const rows=(await this.db.query(`SELECT l.id,l.actor_id AS "actorId",
   l.actor_role AS "actorRole",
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
  const more=rows.length>limit,page=rows.slice(0,limit),last=page[page.length-1];
  // One chain for the app; an entry by or about another family is not shown here.
  const hidden=new Set(await hiddenIds(this.db,user.id,page.flatMap(r=>[r.actorId,r.entityId]).filter((id):id is string=>UUID_ONLY.test(id??''))));
  const items=page.filter(r=>!hidden.has(r.actorId)&&!hidden.has(r.entityId));
  return {items,nextCursor:more?Buffer.from(JSON.stringify([last.createdAt,last.id])).toString('base64url'):null};
 }
 async dashboard(user:AuthenticatedUser){
  const global=this.central(user),branches=user.roleAssignments.filter(a=>a.role===Role.BRANCH_ADMIN&&a.branchId).map(a=>a.branchId!);
  if(!global&&!branches.length)throw new ForbiddenException('Administrative dashboard authority required');
  // Every count is of the viewer's own families ($3).
  // Nobody a private branch hides from this admin is counted (branch-wall.ts).
  const behind=await branchHidden(this.db,user.id);
  const count=(sql:string)=>this.db.query(`${sql} AND cardinality($4::uuid[])>=0 AND cardinality($5::uuid[])>=0`,[global,branches,user.id,behind.persons,behind.accounts]).then(r=>r.rows[0].count);
  const mine=(family:string)=>inFamilySql('$3::uuid',family);
  const [persons,pendingClaims,pendingChanges,pendingLocations]=await Promise.all([
   count(`SELECT count(*)::int AS count FROM persons WHERE NOT is_archived AND ($1 OR branch_id=ANY($2::uuid[])) AND ${mine('family_id')} AND ${shown('id')}`),
   count(`SELECT count(*)::int AS count FROM profile_claims c JOIN persons p ON p.id=c.target_person_id WHERE c.status IN('PENDING_TIER1','PENDING_TIER2','RESUBMITTED','ESCALATED') AND ($1 OR p.branch_id=ANY($2::uuid[])) AND ${mine('p.family_id')} AND ${shown('p.id')} AND ${from('c.claimant_user_id')}`),
   count(`SELECT count(*)::int AS count FROM genealogy_change_requests c LEFT JOIN persons p ON p.id=c.target_person_id WHERE c.status IN('PENDING','RESUBMITTED','ESCALATED') AND ($1 OR p.branch_id=ANY($2::uuid[])) AND ${mine(requestFamilySql('c'))} AND NOT ${hiddenChangeSql('c', '$4::uuid[]', '$5::uuid[]')}`),
   count(`SELECT count(*)::int AS count FROM household_locations WHERE status='PENDING' AND ($1 OR branch_id=ANY($2::uuid[])) AND ${mine('(SELECT family_id FROM persons WHERE id=person_id)')} AND ${shown('person_id')}`),
  ]);
  return {scope:global?'GLOBAL':'ASSIGNED_BRANCHES',persons,pendingClaims,pendingChanges,pendingLocations,generatedAt:new Date().toISOString()};
 }

 /** What is waiting for this administrator. A queue their role may not open is left out altogether. */
 async attention(user:AuthenticatedUser):Promise<AttentionDto>{
  const branchesOf=(...roles:Role[])=>user.roleAssignments.filter(a=>roles.includes(a.role)&&a.branchId).map(a=>a.branchId as string);
  const superAdmin=user.roles.includes(Role.SUPER_ADMIN),central=this.central(user);
  const reviewer=branchesOf(Role.BRANCH_ADMIN,Role.BRANCH_VERIFIER),branchAdmin=branchesOf(Role.BRANCH_ADMIN);
  const moderatorAll=canModerate(user,undefined),own=administeredFamilies(user);
  // A post for a whole family has no branch; its family's admins answer for it.
  const moderator=[...branchesOf(Role.BRANCH_ADMIN,Role.COMMUNITY_MODERATOR),...own];
  const items:AttentionDto['items']=[];
  const behind=await branchHidden(this.db,user.id);
  // Every query takes $1 = sees all branches, $2 = the branches otherwise in reach and $3 = the viewer.
  const add=async(key:AttentionKey,all:boolean,branches:string[],sql:string)=>{
   if(!all&&!branches.length)return;
   // A count over a sub-select has no WHERE of its own yet.
   const result=await this.db.query(`SELECT count(*)::int AS count ${sql} ${sql.endsWith('reported')?'WHERE':'AND'} cardinality($4::uuid[])>=0 AND cardinality($5::uuid[])>=0`,
     [all,branches,user.id,behind.persons,behind.accounts]);
   items.push({key,count:result.rows[0].count});
  };
  const mine=(family:string)=>inFamilySql('$3::uuid',family);
  const personFamily=(person:string)=>mine(`(SELECT family_id FROM persons WHERE id=${person})`);
  await add('claims',superAdmin,reviewer,`FROM profile_claims c JOIN persons p ON p.id=c.target_person_id
    WHERE c.status IN('PENDING_TIER1','PENDING_TIER2','RESUBMITTED','ESCALATED') AND ($1 OR p.branch_id=ANY($2::uuid[])) AND ${mine('p.family_id')} AND ${shown('p.id')} AND ${from('c.claimant_user_id')}`);
  await add('changes',superAdmin,reviewer,`FROM genealogy_change_requests c LEFT JOIN persons p ON p.id=c.target_person_id
    WHERE c.status IN('PENDING','RESUBMITTED','ESCALATED') AND ($1 OR p.branch_id=ANY($2::uuid[])) AND ${mine(requestFamilySql('c'))} AND NOT ${hiddenChangeSql('c', '$4::uuid[]', '$5::uuid[]')}`);
  await add('duplicates',central,reviewer,`FROM duplicate_candidates d JOIN persons a ON a.id=d.person_a_id JOIN persons b ON b.id=d.person_b_id
    WHERE d.status IN('DETECTED','UNDER_REVIEW') AND ($1 OR (a.branch_id=ANY($2::uuid[]) AND b.branch_id=ANY($2::uuid[]))) AND ${mine('a.family_id')} AND ${shown('a.id')} AND ${shown('b.id')}`);
  await add('marriages',central,reviewer,`${WAITING_MARRIAGES_SQL} AND NOT ${disputedMarriageSql('m.a_id','m.b_id')} AND ${personFamily('m.a_id')} AND ${shown('m.a_id')} AND ${shown('m.b_id')}`);
  await add('disputes',superAdmin,own,`FROM profile_claims WHERE status='DISPUTED' AND ($1 OR (SELECT family_id FROM persons WHERE id=target_person_id)=ANY($2::uuid[])) AND ${personFamily('target_person_id')} AND ${shown('target_person_id')}`);
  await add('posts',moderatorAll,moderator,`FROM community_posts p WHERE p.deleted_at IS NULL AND ($1 OR COALESCE(p.branch_id,p.family_id)=ANY($2::uuid[]))
    AND (p.status='PENDING' OR EXISTS(SELECT 1 FROM community_reports r WHERE r.post_id=p.id AND r.status='OPEN')) AND ${mine('p.family_id')} AND ${from('p.author_user_id')}`);
  await add('comments',moderatorAll,moderator,`FROM (SELECT DISTINCT r.comment_id FROM community_comment_reports r
    JOIN community_comments c ON c.id=r.comment_id JOIN community_posts p ON p.id=c.post_id
    WHERE r.status='OPEN' AND p.deleted_at IS NULL AND ($1 OR COALESCE(p.branch_id,p.family_id)=ANY($2::uuid[])) AND ${mine('p.family_id')} AND ${from('c.author_user_id')}) reported`);
  await add('messages',moderatorAll,own,`FROM chat_message_reports WHERE status='OPEN' AND ($1 OR ${reportedInFamiliesSql('(SELECT sender_id FROM chat_messages WHERE id=message_id)','$2')})
    AND ${sharesFamilySql('$3::uuid','(SELECT sender_id FROM chat_messages WHERE id=message_id)')} AND ${from('(SELECT sender_id FROM chat_messages WHERE id=message_id)')}`);
  // The same rows as the page of event and photo reports (ContentReportsService.listReports).
  await add('reports',central,[...branchAdmin,...own],`FROM content_reports r JOIN calendar_events e ON e.id=r.event_id
    WHERE r.status='OPEN' AND e.recurrence_rule_id IS NULL AND ($1 OR COALESCE(e.branch_id,e.family_id)=ANY($2::uuid[])) AND ${mine('e.family_id')} AND ${from('e.host_user_id')}`);
  await add('removals',central,[],`FROM person_removal_requests WHERE status IN('received','first_approved') AND ($1 OR id=ANY($2::uuid[]))
    AND ${mine(`COALESCE((SELECT family_id FROM persons WHERE id=person_id),'${FIRST_FAMILY_ID}'::uuid)`)} AND ${shown('person_id')}`);
  await add('locations',central,branchAdmin,`FROM household_locations WHERE status='PENDING' AND ($1 OR branch_id=ANY($2::uuid[])) AND ${personFamily('person_id')} AND ${shown('person_id')}`);
  return {items,generatedAt:new Date().toISOString()};
 }
}
