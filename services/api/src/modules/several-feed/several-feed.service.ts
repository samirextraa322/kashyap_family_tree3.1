import type { CalendarEventDetailDto } from '@kashyap/contracts';
import { ownPlaceNameSql, placeAssignmentsSql, placeVersionSql } from '../../common/family/place-summary';
import { familyPictureUrl } from '../../common/family/family-picture';
import { BadRequestException, ForbiddenException, Inject, Injectable } from '@nestjs/common';
import { createHash } from 'crypto';
import { Role } from '@kashyap/contracts';
import { memberNameRowsSql, memberNameFromRow, authorFields, type MemberNameRow, type MemberName } from '../../common/names/member-names';
import type { SeveralEventsDto, SeveralFamilyDto, SeveralHomeDto, SeveralItemDto, SeveralPageDto, SeveralUnreadDto } from '@kashyap/contracts';
import { DatabaseService } from '../../database/database.service';
import { APP_CONFIG, AppConfig } from '../../platform/config/app-config';
import { runFamilyRequest, setRequestPlace } from '../../common/family/request-place';
import { allowedFields, uuid } from '../../common/validation/request-fields';
import { feedLimit } from '../../common/search/feed-search';
import { feedHiddenPeopleSql, hiddenEventHostsSql } from '../../database/repositories/branch-wall';
import { severalCircleSetsSql, severalCircles, severalMaySeeAuthor, linkRequestParticipantSql, authorPhotoSubquerySql, canSeePersonPhoto, photoVersionOf, type PersonPhotoRow, type SeveralCircleData, type FamilyCircles, PrivacyEngineService } from '../genealogy';
import { heldNotices, personNoticeFactsSql, type PersonNoticeFact, eventListVisibility, adBirthdayCelebrationDate, birthMonthDaysCelebratedOn, recipientMaySeeBirthday, nptDateString, shiftCalendarDate, remembrancePerson, shraddhaRemindersEnabled, verifiedCalendarIdentity, birthdayEligiblePersonSql, birthdayPersonColumnsSql, type BirthdayPersonRow, dayVisibleSql, loadReaderDays, withDays } from '../calendar';
import { eventDaysEnabled } from '../../platform/config/event-days';
import { confirmationFeedSql } from '../change-requests';
import { notificationVisibleSql, ownJoinResultSql } from '../notifications';
import { postAnswerRowsSql, communityFeedWhereSql } from '../community/community.module';

interface Place extends SeveralCircleData {
  id: string; family_id: string; person_id: string; role: 'OWNER'|'ADMIN'|'MEMBER';
  picture_asset_id?: string|null; place_version?: string;
  version: number; policy_version: number; own_name: string|null;
  name_english: string|null; name_nepali: string|null;
  assignments: Array<{role:string;branchId:string|null}>;
  settings_version: string; visibility_setting_count:number; circles?: FamilyCircles; birthdays:Array<BirthdayPersonRow & {name:string|null}>;
}
interface Row { id:string; family_id:string; kind:SeveralItemDto['kind']; sort:string; item:SeveralItemDto; author_data?:MemberNameRow|null; author_photo_data?:PersonPhotoRow|null }
interface Key { sort:string; kind:string; familyId:string; id:string }
interface Options { events:boolean; limit:number; from:string; to:string; family?:string }
const empty = (): SeveralPageDto => ({status:'available',items:[],nextCursor:null});
const unavailable = (): SeveralPageDto => ({status:'unavailable',items:[],nextCursor:null});
const unreadUnavailable = (): SeveralUnreadDto => ({status:'unavailable',families:[],notifications:null,chat:null});
const compare = (a:Key,b:Key) => a.sort.localeCompare(b.sort)||a.kind.localeCompare(b.kind)||a.familyId.localeCompare(b.familyId)||a.id.localeCompare(b.id);
const keyOf = (r:Row):Key => ({sort:r.sort,kind:r.kind,familyId:r.family_id,id:r.id});

/** These live places are checked again in every content statement, before filtering/counting/paging. */
const livePlaces = `SELECT m.* FROM family_memberships m JOIN families f ON f.id=m.family_id AND f.status='ACTIVE'
  JOIN user_accounts account ON account.id=m.account_id AND account.is_active AND NOT account.is_suspended AND account.deleted_at IS NULL
  JOIN persons own ON own.id=m.person_id AND own.family_id=m.family_id AND own.is_claimed AND own.claimed_user_id=m.account_id
    AND NOT own.is_archived AND own.privacy_redacted_at IS NULL
  WHERE m.account_id=$1 AND m.status='ACTIVE' AND ($2::uuid IS NULL OR m.family_id=$2)`;

/** The canonical branch rule with a set-based household/block check for aggregate feeds. */
const feedHiddenPersonsSql = () => feedHiddenPeopleSql('$1::uuid','SELECT family_id FROM live');

@Injectable()
export class SeveralFeedService {
  private readonly privacy=new PrivacyEngineService();
  // This shared pool also serves released reads. A startup JIT override would change those reads;
  // Supavisor also uses a startup option named jit for authentication. Keep pool settings untouched.
  constructor(private readonly db:DatabaseService,@Inject(APP_CONFIG) private readonly config:AppConfig) {}

  private options(query:Record<string,unknown>,family:string|undefined,events=false):Options {
    allowedFields(query,events?['fromMonth','toMonth','limit','cursor']:['limit','datesCursor','newsCursor','requestsCursor']);
    const limit=feedLimit(query.limit??20);
    if(family!==undefined) family=uuid(family,'family').toLowerCase();
    let from=nptDateString(new Date()),to=shiftCalendarDate(from,30);
    if(events) {
      const month=(raw:unknown):string=>{
        if(typeof raw!=='string'||!/^20\d\d-(0[1-9]|1[0-2])$/.test(raw)) throw new BadRequestException('Use YYYY-MM months');
        return raw;
      };
      const start=month(query.fromMonth),end=month(query.toMonth??query.fromMonth);
      const distance=(Number(end.slice(0,4))-Number(start.slice(0,4)))*12+Number(end.slice(5))-Number(start.slice(5));
      if(distance<0||distance>11) throw new BadRequestException('Choose 1..12 months');
      from=`${start}-01`;
      const after=new Date(`${end}-01T00:00:00Z`);after.setUTCMonth(after.getUTCMonth()+1);
      to=after.toISOString().slice(0,10);
    } else to=shiftCalendarDate(to,1);
    return {events,limit,from,to,family};
  }

  private async places(accountId:string,options:Options):Promise<Place[]> {
    const rows=(await this.db.query<Place>(`/* R13 places: one read, all families, bounded viewer walks */
      WITH live AS MATERIALIZED (${livePlaces}), reach AS (
        SELECT (max(value::text) FILTER (WHERE setting_key='visibility.relatives_generations'))::int AS relatives_generations,
          NULLIF((max(value::text) FILTER (WHERE setting_key='visibility.family_line_generations'))::int,0) AS line_generations,
          count(*)::int AS visibility_setting_count, string_agg(setting_key||':'||version,',' ORDER BY setting_key) AS settings_version
        FROM application_settings WHERE setting_key IN ('visibility.relatives_generations','visibility.family_line_generations')),
        circle_sets AS MATERIALIZED (${severalCircleSetsSql()})
      SELECT m.id,m.family_id,m.person_id,m.role,m.version,m.policy_version,f.name_english,f.name_nepali,f.picture_asset_id,${placeVersionSql()} AS place_version,
        ${ownPlaceNameSql()} AS own_name,
        ${placeAssignmentsSql()} AS assignments,
        reach.*, circles.links,circles.around_links,circles.subjects,
        CASE WHEN $3::boolean THEN COALESCE((SELECT jsonb_agg(birth) FROM (
          SELECT ${birthdayPersonColumnsSql},(SELECT full_name FROM person_names WHERE person_id=p.id ORDER BY is_primary DESC,id LIMIT 1) AS name
          FROM persons p JOIN user_accounts reader ON reader.id=$1
          WHERE p.family_id=m.family_id AND ${birthdayEligiblePersonSql} AND p.id<>m.person_id AND ${verifiedCalendarIdentity('reader')}
            AND to_char(p.birth_date_ad,'MM-DD')=ANY($4::text[])
            AND NOT EXISTS(SELECT 1 FROM chat_blocks block WHERE (block.blocker_id=$1 AND block.blocked_id=p.claimed_user_id) OR (block.blocked_id=$1 AND block.blocker_id=p.claimed_user_id))
          ORDER BY p.id LIMIT 5001) birth),'[]'::jsonb) ELSE '[]'::jsonb END AS birthdays
      FROM live m JOIN families f ON f.id=m.family_id CROSS JOIN reach
      JOIN circle_sets circles ON circles.family_id=m.family_id ORDER BY m.family_id`,[accountId,options.family??null,this.config.birthdays?.enabled===true,this.monthDays(options)])).rows;
    if(options.family&&!rows.length) throw new ForbiddenException({errorCode:'FAMILY_CONTEXT_INVALID',message:'Choose an available family.'});
    for(const row of rows) {
      if(row.visibility_setting_count!==2||!Number.isInteger(row.relatives_generations)) throw new Error('Visibility settings unavailable');
      row.circles=severalCircles(row.person_id,row);
    }
    return rows;
  }

  private monthDays(options:Options):string[] {
    const found=new Set<string>();
    for(let day=options.from;day<options.to;day=shiftCalendarDate(day,1))for(const md of birthMonthDaysCelebratedOn(day))found.add(md);
    return [...found];
  }
  private family(place:Place):SeveralFamilyDto {
    const name=place.name_english??place.name_nepali??'';
    return {id:place.family_id,nameEnglish:place.name_english,nameNepali:place.name_nepali,pictureUrl:familyPictureUrl(place.family_id,place.picture_asset_id),
      letter:[...name.trim()][0]??'',personId:place.person_id,ownName:place.own_name,
      rights:{membershipRole:place.role,roles:[...new Set(['VERIFIED_MEMBER',...(place.role==='MEMBER'?[]:['BRANCH_ADMIN']),...place.assignments.map(r=>r.role)])],branchIds:[...new Set(place.assignments.flatMap(r=>r.branchId?[r.branchId]:[]))]}};
  }
  private scoped<T>(accountId:string,place:Place,work:()=>T):T {
    return runFamilyRequest(()=>{setRequestPlace({accountId,familyId:place.family_id,personId:place.person_id});return work();});
  }
  private binding(accountId:string,places:Place[],options:Options,part:string):string {
    return createHash('sha256').update(JSON.stringify([1,accountId,part,options.from,options.to,options.family??null,
      places.map(p=>[p.id,p.version,p.policy_version,p.settings_version,p.place_version])])).digest('hex');
  }
  private cursor(raw:unknown,binding:string):Key|null {
    if(raw===undefined) return null;
    const bad=()=>new BadRequestException('Invalid or stale feed cursor');
    if(typeof raw!=='string'||raw.length>2000||!/^[\w-]+$/.test(raw)) throw bad();
    let value:unknown;
    try {value=JSON.parse(Buffer.from(raw,'base64url').toString('utf8'));}catch{throw bad();}
    if(!Array.isArray(value)||value.length!==5||value[0]!==binding||value.slice(1).some(v=>typeof v!=='string')) throw bad();
    const [,sort,kind,familyId,id]=value as string[];
    if(!/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}$/.test(sort)||!['EVENT','BIRTHDAY','REMEMBRANCE','POST','LINK_REQUEST','RELATIVE_INVITATION','ADDITION_TO_CONFIRM'].includes(kind))throw bad();
    uuid(familyId);uuid(id);
    return {sort,kind,familyId,id};
  }
  private page(rows:Row[],options:Options,binding:string,before:Key|null,descending=false):SeveralPageDto {
    const filtered=rows.filter(r=>!before||(descending?compare(keyOf(r),before)<0:compare(keyOf(r),before)>0))
      .sort((a,b)=>(descending?-1:1)*compare(keyOf(a),keyOf(b)));
    const shown=filtered.slice(0,options.limit),last=shown.at(-1);
    return {status:'available',items:shown.map(r=>r.item),nextCursor:filtered.length>options.limit&&last?
      Buffer.from(JSON.stringify([binding,last.sort,last.kind,last.family_id,last.id])).toString('base64url'):null};
  }
  /** Canonical policies are compiled once against a relation alias, never a family literal. */
  private policy(place:Place, build:()=>string):string {
    return this.scoped('',place,()=>{
      let sql=build();
      // Reuse this statement's family-keyed wall instead of embedding another quoted graph.
      const hosts=`SELECT $1::uuid AS viewer_id,host.id FROM hidden_people h JOIN user_accounts host ON host.person_id=h.person_id WHERE h.family_id=scope.family_id
        UNION SELECT $1::uuid,fm.account_id FROM hidden_people h JOIN family_memberships fm ON fm.person_id=h.person_id WHERE h.family_id=scope.family_id`;
      for(const viewer of [undefined,'$1::uuid'])sql=sql.replaceAll(hiddenEventHostsSql(viewer),hosts);
      return sql;
    }).replaceAll(`'${place.family_id}'::uuid`,'scope.family_id');
  }
  private inputs(places:Place[]):string {
    return JSON.stringify(places.map(place=>{
      const moderated=place.role!=='MEMBER'?[place.family_id]:[];
      for(const role of place.assignments)if(['BRANCH_ADMIN','COMMUNITY_MODERATOR'].includes(role.role)&&role.branchId)moderated.push(role.branchId);
      return {family_id:place.family_id,name:place.name_english??place.name_nepali??'',branches:this.family(place).rights.branchIds,
        moderated,near:[...place.circles!.seen].filter(([,circle])=>circle!=='LINE').map(([id])=>id)};
    }));
  }
  private async readRows(accountId:string,places:Place[],options:Options,selects:string[],params:unknown[],before:Key|null,descending=false,withHiddenAccounts=false):Promise<Row[]> {
    if(!places.length)return [];
    const operator=descending?'<':'>';
    const input=this.param(params,this.inputs(places));
    const hidden=feedHiddenPersonsSql();
    const hiddenAccounts=withHiddenAccounts?`hidden_accounts AS MATERIALIZED (
        SELECT DISTINCT h.family_id,fm.account_id AS id FROM hidden_people h
          JOIN family_memberships fm ON fm.person_id=h.person_id AND fm.family_id=h.family_id
        UNION SELECT DISTINCT h.family_id,hp.claimed_user_id AS id FROM hidden_people h
          JOIN persons hp ON hp.id=h.person_id AND hp.family_id=h.family_id WHERE hp.claimed_user_id IS NOT NULL),`:'';
    const result=await this.db.query<Row>(`WITH live AS MATERIALIZED (${livePlaces}),
      scopes AS MATERIALIZED (SELECT i.* FROM jsonb_to_recordset(${input}::jsonb) i(family_id uuid,name text,branches uuid[],moderated uuid[],near uuid[]) JOIN live m USING(family_id)),
      hidden_people AS MATERIALIZED (${hidden}),
      ${hiddenAccounts}
      candidates AS (SELECT source.* FROM scopes scope CROSS JOIN LATERAL (${selects.map(sql=>sql.startsWith('WITH ')?`(${sql})`:sql).join(' UNION ALL ')}) source)
      SELECT * FROM candidates WHERE ($3::text IS NULL OR (sort,kind,family_id,id) ${operator} ($3::text,$4::text,$5::uuid,$6::uuid))
      ORDER BY sort ${descending?'DESC':'ASC'},kind ${descending?'DESC':'ASC'},family_id ${descending?'DESC':'ASC'},id ${descending?'DESC':'ASC'} LIMIT $7`,
      [accountId,options.family??null,before?.sort??null,before?.kind??null,before?.familyId??null,before?.id??null,options.limit+1,...params]);
    return result.rows;
  }

  private async dates(accountId:string,places:Place[],options:Options,before:Key|null):Promise<Row[]> {
    const params:unknown[]=[`${options.from}T00:00:00+05:45`,`${options.to}T00:00:00+05:45`];
    const place=places[0];
    if(!place)return [];
    const selects=[this.policy(place,()=>`SELECT e.id,e.family_id,'EVENT'::text AS kind,
      to_char(e.starts_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US') AS sort,
      jsonb_build_object('id',e.id,'familyId',e.family_id,'familyName',scope.name,'kind','EVENT','date',e.starts_at,
        'dateBs',e.date_bs,'title',e.title,'location',e.location,'lifecycleState',e.lifecycle_state) AS item
      FROM calendar_events e JOIN live m ON m.family_id=e.family_id JOIN user_accounts u ON u.id=m.account_id
      WHERE e.family_id=scope.family_id ${options.events?'':"AND e.lifecycle_state='ACTIVE'"}
        AND e.starts_at >= $8::timestamptz AND e.starts_at < $9::timestamptz AND ${eventListVisibility('e','u','$1::uuid')}`)];
    // An event with several days: one item, at the first day of the reader's own inside the window.
    // Without a time the date is the day itself, as for any all-day item.
    if(eventDaysEnabled())selects.push(this.policy(place,()=>`SELECT e.id,e.family_id,'EVENT'::text AS kind,
      to_char(rd.at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US') AS sort,
      jsonb_build_object('id',e.id,'familyId',e.family_id,'familyName',scope.name,'kind','EVENT',
        'date',CASE WHEN rd.timed THEN to_jsonb(rd.at) ELSE to_jsonb(rd.date_ad) END,
        'dateBs',rd.date_bs,'title',e.title,'location',rd.place,'lifecycleState',e.lifecycle_state,'severalDays',TRUE) AS item
      FROM calendar_events e JOIN live m ON m.family_id=e.family_id JOIN user_accounts u ON u.id=m.account_id
      JOIN LATERAL (SELECT (d.date_ad+COALESCE(d.start_time,'00:00')) AT TIME ZONE 'Asia/Kathmandu' AS at,
          d.start_time IS NOT NULL AS timed,d.date_ad,d.date_bs,d.place FROM event_days d
        WHERE d.event_id=e.id AND d.cancelled_at IS NULL AND ${dayVisibleSql('d','e','u')}
          AND (d.date_ad+COALESCE(d.start_time,'00:00')) AT TIME ZONE 'Asia/Kathmandu'>=$8::timestamptz
          AND (d.date_ad+COALESCE(d.start_time,'00:00')) AT TIME ZONE 'Asia/Kathmandu'<$9::timestamptz
        ORDER BY d.day,d.start_time NULLS FIRST,d.position LIMIT 1) rd ON TRUE
      WHERE e.family_id=scope.family_id AND e.has_days ${options.events?'':"AND e.lifecycle_state='ACTIVE'"}
        AND ${eventListVisibility('e','u','$1::uuid')}`));
    const allBirthdays:Array<{family_id:string;id:string;date:string;name:string|null}>=[];
    for(const place of places)this.scoped(accountId,place,()=>{
      if(place.birthdays.length>5000)throw new Error('Birthday candidates unavailable');
      const birthdays:Array<{id:string;date:string;name:string|null}>=[];
      for(const p of place.birthdays) {
        if(!recipientMaySeeBirthday({dobVisibility:p.dob_visibility,profileVisibility:p.profile_visibility,
          minor:this.privacy.isMinorOrUncertainAge({...p,living_status:p.living_status as never}),
          circle:place.circles!.seen.get(p.id)??null,immediate:place.circles!.immediate.has(p.id)}))continue;
        for(let year=Number(options.from.slice(0,4));year<=Number(options.to.slice(0,4));year++) {
          const date=adBirthdayCelebrationDate(p.birth_date_ad,year);
          if(date&&date>=options.from&&date<options.to)birthdays.push({id:p.id,date,name:p.name});
        }
      }
      allBirthdays.push(...birthdays.map(b=>({...b,family_id:place.family_id})));
    });
    const data=this.param(params,JSON.stringify(allBirthdays));
    selects.push(`SELECT b.id,m.family_id,'BIRTHDAY'::text AS kind,
      to_char((b.date::date::timestamp AT TIME ZONE 'Asia/Kathmandu') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US') AS sort,
      jsonb_build_object('id',b.id,'familyId',m.family_id,'familyName',scope.name,'kind','BIRTHDAY','date',b.date,'title',b.name) AS item
      FROM jsonb_to_recordset(${data}::jsonb) b(family_id uuid,id uuid,date text,name text)
      JOIN live m ON m.family_id=b.family_id JOIN persons p ON p.id=b.id AND p.family_id=m.family_id
      WHERE b.family_id=scope.family_id AND ${birthdayEligiblePersonSql} AND p.id NOT IN (SELECT person_id FROM hidden_people WHERE family_id=scope.family_id)`);
    if(shraddhaRemindersEnabled()) {
      const audiences=this.param(params,JSON.stringify(places.flatMap(p=>[...p.circles!.seen].map(([id,circle])=>({family_id:p.family_id,id,circle})))));
      selects.push(`SELECT d.id,p.family_id,'REMEMBRANCE'::text AS kind,
        to_char((d.date_ad::timestamp AT TIME ZONE 'Asia/Kathmandu') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US') AS sort,
        jsonb_build_object('id',d.id,'familyId',p.family_id,'familyName',scope.name,'kind','REMEMBRANCE','date',d.date_ad,'dateBs',d.date_bs,
          'title',(SELECT full_name FROM person_names WHERE person_id=p.id ORDER BY is_primary DESC,id LIMIT 1),'location',d.place) AS item
        FROM shraddha_days d JOIN persons p ON p.id=d.person_id JOIN shraddha_people s ON s.person_id=p.id AND s.remember
        JOIN live m ON m.family_id=p.family_id WHERE p.family_id=scope.family_id AND ${remembrancePerson('p')}
          AND d.date_ad >= ($8::timestamptz AT TIME ZONE 'Asia/Kathmandu')::date AND d.date_ad < ($9::timestamptz AT TIME ZONE 'Asia/Kathmandu')::date
          AND EXISTS(SELECT 1 FROM jsonb_to_recordset(${audiences}::jsonb) c(family_id uuid,id uuid,circle text)
            WHERE c.family_id=p.family_id AND c.id=p.id AND (d.audience NOT IN ('CLOSE','RELATIVES') OR c.circle='CLOSE' OR (d.audience='RELATIVES' AND c.circle='RELATIVES')))
          AND p.id NOT IN (SELECT person_id FROM hidden_people WHERE family_id=scope.family_id)`);
    }
    // All sources are authorized before the one global keyset and limit.
    const rows=await this.readRows(accountId,places,options,selects,params,before);
    await this.addSchedules(accountId,places,rows);
    return rows;
  }
  /** One read for each family that has such an event on the page, however many events those are. */
  private async addSchedules(accountId:string,places:Place[],rows:Row[]):Promise<void> {
    type DaysItem={severalDays?:boolean;schedule?:unknown;lastDate?:string|null};
    const several=rows.filter(r=>(r.item as unknown as DaysItem).severalDays);
    for(const place of places) {
      const own=several.filter(r=>r.family_id===place.family_id);
      if(!own.length)continue;
      const found=await this.scoped(accountId,place,()=>loadReaderDays(this.db,own.map(r=>r.id),accountId));
      for(const row of own) {
        const item=row.item as unknown as DaysItem;
        const schedule=withDays({} as CalendarEventDetailDto,found.get(row.id),false).schedule!;
        delete item.severalDays;
        item.schedule=schedule;
        item.lastDate=schedule.last.date;
      }
    }
  }
  /** Appends a value after the seven common pagination parameters. */
  private param(params:unknown[],value:unknown):string {params.push(value);return `$${7+params.length}`;}

  private async news(accountId:string,places:Place[],options:Options,before:Key|null):Promise<Row[]> {
    const params:unknown[]=[];
    if(!places.length)return [];
    const parameters=['$1','FALSE','scope.branches','NULL','FALSE','FALSE','scope.moderated','NULL','FALSE','FALSE','NULL','NULL','NULL','NULL','NULL','scope.near','NULL'];
    const predicate=this.policy(places[0],()=>communityFeedWhereSql()).replace(/\$(\d+)/g,(_,n:string)=>parameters[Number(n)-1]);
    const author=this.policy(places[0],()=>memberNameRowsSql()).replaceAll('$1','ARRAY[p.author_user_id]').replaceAll('$2','$1').replaceAll('$3','TRUE');
    const authorPhoto=authorPhotoSubquerySql('p.family_id','p.author_user_id','$1');
    const selects=[`SELECT p.id,p.family_id,'POST'::text AS kind,to_char(p.created_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US') AS sort,
      jsonb_build_object('id',p.id,'familyId',p.family_id,'familyName',scope.name,'kind','POST','date',p.created_at,'title',p.title,'content',p.content,
        'category',p.category,'moderationStatus',p.status,'fullMembersOnly',COALESCE(p.full_members_only,FALSE),'commentsEnabled',COALESCE(p.comments_enabled,TRUE),
        'media',(SELECT json_build_object('assetId',a.id,'mimeType',a.mime_type,'fileName',a.file_name)
          FROM community_post_media pm JOIN media_assets a ON a.id=pm.asset_id
          WHERE pm.post_id=p.id AND pm.removed_at IS NULL AND pm.reel_status IS NULL AND pm.reel_duration_seconds IS NULL
            AND a.bucket='private-community' AND a.quarantine_status='CLEAN' AND a.retention_status IN ('ACTIVE','LEGAL_HOLD')
          ORDER BY pm.created_at ASC,a.id ASC LIMIT 1),
        'photos',COALESCE((SELECT json_agg(json_build_object('assetId',a.id,'mimeType',a.mime_type,'fileName',a.file_name) ORDER BY pm.created_at,pm.asset_id)
          FROM community_post_media pm JOIN media_assets a ON a.id=pm.asset_id
          WHERE pm.post_id=p.id AND pm.removed_at IS NULL AND pm.reel_status IS NULL AND pm.reel_duration_seconds IS NULL
            AND a.bucket='private-community' AND a.quarantine_status='CLEAN' AND a.retention_status IN ('ACTIVE','LEGAL_HOLD')), '[]'::json),
        'likesCount',(SELECT count(*)::int FROM community_reactions r WHERE r.post_id=p.id
          AND (r.user_id=$1 OR NOT EXISTS(SELECT 1 FROM hidden_accounts h WHERE h.family_id=p.family_id AND h.id=r.user_id))),
        'isLiked',EXISTS(SELECT 1 FROM community_reactions r WHERE r.post_id=p.id AND r.user_id=$1),
        'commentsCount',(SELECT count(*)::int FROM community_comments c WHERE c.post_id=p.id AND c.deleted_at IS NULL
          AND (COALESCE(p.branch_id,p.family_id)=ANY(scope.moderated)
            OR NOT EXISTS(SELECT 1 FROM chat_blocks b WHERE (b.blocker_id=$1 AND b.blocked_id=c.author_user_id) OR (b.blocker_id=c.author_user_id AND b.blocked_id=$1)))
          AND (c.author_user_id=$1 OR NOT EXISTS(SELECT 1 FROM hidden_accounts h WHERE h.family_id=p.family_id AND h.id=c.author_user_id)))) AS item,
      (SELECT to_jsonb(author_row) FROM (${author}) author_row LIMIT 1) AS author_data,
      (SELECT to_jsonb(photo_row) FROM (${authorPhoto}) photo_row LIMIT 1) AS author_photo_data
      FROM community_posts p JOIN live m ON m.family_id=p.family_id
      ${predicate} AND p.family_id=scope.family_id
      AND NOT EXISTS(SELECT 1 FROM persons author JOIN hidden_people h ON h.person_id=author.id AND h.family_id=p.family_id
        WHERE author.claimed_user_id=p.author_user_id AND author.family_id=p.family_id)`];
    const rows=await this.readRows(accountId,places,options,selects,params,before,true,true);
    for(const row of rows) {
      const place=places.find(p=>p.family_id===row.family_id)!;
      const names=new Map<string,MemberName>();
      const viewer={userId:accountId,personId:place.person_id,roles:this.family(place).rights.roles as Role[],
        roleAssignments:place.assignments.map(a=>({role:a.role as Role,branchId:a.branchId})),branchIds:this.family(place).rights.branchIds,isVerifiedMember:true,circles:place.circles};
      if(row.author_data) {
        const name=memberNameFromRow(row.author_data,accountId,person=>!this.privacy.isRecordVisible(person,viewer)?false:
          this.privacy.isNearRelative(viewer,person.id)||this.privacy.isAuthorizedAdmin(viewer,person.branch_id)?'NEAR':'NAME');
        if(name)names.set(row.author_data.id,name);
      }
      const authorPhoto=row.author_data&&names.has(row.author_data.id)&&row.author_photo_data
        &&row.author_photo_data.id===row.author_data.person.id&&row.author_photo_data.family_id===row.family_id
        &&canSeePersonPhoto(row.author_photo_data,viewer,this.privacy)
        ?{personId:row.author_photo_data.id,version:photoVersionOf(row.author_photo_data)}:undefined;
      row.item={...row.item,...authorFields(names,row.author_data?.id),...(authorPhoto?{authorPhoto}:{})};
    }
    return rows;
  }

  async home(accountId:string,query:Record<string,unknown>,family?:string):Promise<SeveralHomeDto> {
    const options=this.options(query,family);
    const result:SeveralHomeDto={families:[],comingDates:empty(),news:empty(),openRequests:empty(),unread:unreadUnavailable(),unavailable:[]};
    let places:Place[];
    try {places=await this.places(accountId,options);result.families=places.map(p=>this.family(p));}
    catch(error) {if(error instanceof ForbiddenException)throw error;return {...result,comingDates:unavailable(),news:unavailable(),openRequests:unavailable(),unavailable:['families','comingDates','news','openRequests','unread']};}
    const datesBinding=this.binding(accountId,places,options,'dates'),newsBinding=this.binding(accountId,places,options,'news'),requestsBinding=this.binding(accountId,places,options,'requests');
    // Validate every cursor before doing more I/O; a stale cursor is not a partial outage.
    const datesBefore=this.cursor(query.datesCursor,datesBinding),newsBefore=this.cursor(query.newsCursor,newsBinding),requestsBefore=this.cursor(query.requestsCursor,requestsBinding);
    try {result.comingDates=this.page(await this.dates(accountId,places,options,datesBefore),options,datesBinding,datesBefore);}catch{result.comingDates=unavailable();result.unavailable.push('comingDates');}
    try {result.news=this.page(await this.news(accountId,places,options,newsBefore),options,newsBinding,newsBefore,true);}catch{result.news=unavailable();result.unavailable.push('news');}
    try {const work=await this.requestsAndUnread(accountId,places,options,requestsBefore);result.openRequests=this.page(work.rows,options,requestsBinding,requestsBefore,true);result.unread=work.unread;if(work.unread.status==='unavailable')result.unavailable.push('unread');}catch{result.openRequests=unavailable();result.unavailable.push('openRequests','unread');}
    return result;
  }
  async events(accountId:string,query:Record<string,unknown>,family?:string):Promise<SeveralEventsDto> {
    const options=this.options(query,family,true);
    let places:Place[];
    try {places=await this.places(accountId,options);}catch(error){if(error instanceof ForbiddenException)throw error;return {families:[],events:unavailable(),unavailable:['families','events']};}
    const binding=this.binding(accountId,places,options,'events'),before=this.cursor(query.cursor,binding);
    try {return {families:places.map(p=>this.family(p)),events:this.page(await this.dates(accountId,places,options,before),options,binding,before),unavailable:[]};}
    catch{return {families:places.map(p=>this.family(p)),events:unavailable(),unavailable:['events']};}
  }
  private async requestsAndUnread(accountId:string,places:Place[],options:Options,before:Key|null):Promise<{rows:Row[];unread:SeveralUnreadDto}> {
    if(!places.length)return {rows:[],unread:{status:'available',families:[],notifications:0,chat:0}};
    const place=places[0];
    const hidden='ARRAY(SELECT id FROM hidden_accounts WHERE family_id=scope.family_id)';
    const visible=(answers:string)=>this.policy(place,()=>notificationVisibleSql('ARRAY[]::uuid[]',answers,hidden));
    const additions=this.policy(place,()=>confirmationFeedSql(`'${place.family_id}'::uuid`,'$1::uuid','local_hidden_people','local_hidden_accounts'));
    const participant=this.policy(place,()=>linkRequestParticipantSql('$1'));
    const answers=this.policy(place,()=>postAnswerRowsSql('LINE')).replaceAll('$2',"'LINE'").replaceAll('$3','NULL');
    // Unread notices about a Person in the counts below, with what is needed to ask whether they still hold.
    const personFacts=this.policy(place,()=>personNoticeFactsSql(
      `SELECT n.outbox_id, n.recipient_user_id AS account_id FROM scopes scope JOIN notification_inbox n ON n.family_id=scope.family_id
        WHERE n.recipient_user_id=$1 AND n.read_at IS NULL AND n.category IN ('BIRTHDAY','REMEMBRANCE') AND ${notificationVisibleSql('ARRAY[]::uuid[]','ARRAY[]::uuid[]','ARRAY[]::uuid[]')}`,
      'NOT EXISTS(SELECT 1 FROM hidden_people h WHERE h.family_id=p.family_id AND h.person_id=p.id)',
      '(SELECT l.person_id FROM live l WHERE l.family_id=p.family_id)'));
    // What became of their own request to join another family: in the notice list, and in no family of theirs.
    const ownResults=`SELECT count(*)::int FROM notification_inbox n WHERE n.recipient_user_id=$1 AND n.read_at IS NULL
      AND NOT EXISTS(SELECT 1 FROM family_memberships mine WHERE mine.account_id=$1 AND mine.family_id=n.family_id AND mine.status='ACTIVE')
      AND ${ownJoinResultSql('$1::uuid','n.outbox_id')}`;
    interface Work { own_results:number; person_notices:PersonNoticeFact[]; rows:Row[]; counts:Array<{family_id:string;notifications:number;chat:number}>;
      answers:Array<{outbox_id:string;family_id:string;audience:string;person_id:string|null}> }
    const work=(await this.db.query<Work>(`/* R13 requests and unread, one batched statement */
      WITH live AS MATERIALIZED (${livePlaces}),
      scopes AS MATERIALIZED (SELECT i.* FROM jsonb_to_recordset($8::jsonb) i(family_id uuid,name text) JOIN live m USING(family_id)),
      hidden_people AS MATERIALIZED (${feedHiddenPersonsSql()}),
      hidden_accounts AS MATERIALIZED (SELECT DISTINCT h.family_id,fm.account_id AS id FROM hidden_people h
        JOIN family_memberships fm ON fm.person_id=h.person_id AND fm.family_id=h.family_id),
      additions AS MATERIALIZED (SELECT r.* FROM scopes scope CROSS JOIN LATERAL (
        WITH local_hidden_people AS MATERIALIZED (SELECT person_id FROM hidden_people WHERE family_id=scope.family_id),
          local_hidden_accounts AS MATERIALIZED (SELECT id FROM hidden_accounts WHERE family_id=scope.family_id)
        SELECT * FROM (${additions}) eligible) r),
      candidates AS (
        SELECT lr.id,pp.family_id,'LINK_REQUEST'::text AS kind,
          to_char(lr.created_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US') AS sort,
          jsonb_build_object('id',lr.id,'familyId',pp.family_id,'familyName',scope.name,'kind','LINK_REQUEST','date',lr.created_at,'title',NULL) AS item
        FROM link_requests lr JOIN persons pp ON pp.id=lr.parent_person_id JOIN scopes scope ON scope.family_id=pp.family_id
        LEFT JOIN persons cp ON cp.id=lr.child_person_id
        WHERE ${participant} AND lr.status IN ('proposed','half_accepted','needs_review')
          AND NOT EXISTS(SELECT 1 FROM hidden_people h WHERE h.family_id=scope.family_id AND (h.person_id=pp.id OR h.person_id=cp.id))
        UNION ALL
        SELECT r.id,p.family_id,'RELATIVE_INVITATION'::text AS kind,
          to_char(r.opened_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US') AS sort,
          jsonb_build_object('id',r.id,'familyId',p.family_id,'familyName',scope.name,'kind','RELATIVE_INVITATION','date',r.opened_at,'title',NULL) AS item
        FROM relative_invitations r JOIN persons p ON p.id=r.target_person_id JOIN scopes scope ON scope.family_id=p.family_id
        WHERE r.inviter_user_id=$1 AND r.status='WAITING' AND r.expires_at>NOW()
          AND NOT EXISTS(SELECT 1 FROM hidden_people h WHERE h.family_id=scope.family_id AND h.person_id=p.id)
        UNION ALL
        SELECT r.id,r.family_id,'ADDITION_TO_CONFIRM'::text AS kind,
          to_char(r.created_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US') AS sort,
          jsonb_build_object('id',r.id,'familyId',r.family_id,'familyName',scope.name,'kind','ADDITION_TO_CONFIRM','date',r.created_at,
            'title',COALESCE(NULLIF(r.proposed_changes->>'primaryNameEnglish',''),NULLIF(r.proposed_changes->>'primaryNameNepali',''))) AS item
        FROM additions r JOIN scopes scope ON scope.family_id=r.family_id),
      page AS (SELECT * FROM candidates WHERE ($3::text IS NULL OR (sort,kind,family_id,id)<($3::text,$4::text,$5::uuid,$6::uuid))
        ORDER BY sort DESC,kind DESC,family_id DESC,id DESC LIMIT $7),
      counts AS (SELECT scope.family_id,count(n.id)::int AS notifications,count(n.id) FILTER(WHERE n.category='CHAT')::int AS chat
        FROM scopes scope LEFT JOIN (notification_inbox n JOIN user_accounts u ON u.id=n.recipient_user_id)
          ON n.family_id=scope.family_id AND n.recipient_user_id=$1 AND n.read_at IS NULL AND ${visible('ARRAY[]::uuid[]')}
        GROUP BY scope.family_id),
      answers AS (SELECT a.outbox_id,scope.family_id,a.audience,a.person_id FROM scopes scope
        CROSS JOIN LATERAL (${answers}) a
        JOIN notification_inbox n ON n.outbox_id=a.outbox_id AND n.recipient_user_id=$1 AND n.read_at IS NULL AND n.family_id=scope.family_id
        WHERE NOT (a.user_id=ANY(${hidden})) AND ${visible('ARRAY[n.outbox_id]')} LIMIT 5001)
      SELECT COALESCE((SELECT jsonb_agg(f) FROM (${personFacts}) f),'[]') AS person_notices,
        (${ownResults}) AS own_results,
        COALESCE((SELECT jsonb_agg(page) FROM page),'[]') AS rows,
        COALESCE((SELECT jsonb_agg(counts) FROM counts),'[]') AS counts,
        COALESCE((SELECT jsonb_agg(answers) FROM answers),'[]') AS answers`,
      [accountId,options.family??null,before?.sort??null,before?.kind??null,before?.familyId??null,before?.id??null,options.limit+1,this.inputs(places)])).rows[0];
    if(work.answers.length>5000)return {rows:work.rows,unread:unreadUnavailable()};
    const answered=new Map<string,Set<string>>();
    for(const answer of work.answers) {
      const place=places.find(p=>p.family_id===answer.family_id)!;
      if(answer.audience!=='EVERYONE'&&(!answer.person_id||!severalMaySeeAuthor(place.person_id,answer.person_id,place)))continue;
      const ids=answered.get(answer.family_id)??new Set<string>();ids.add(answer.outbox_id);answered.set(answer.family_id,ids);
    }
    // A notice about somebody the reader may no longer be told of is not counted.
    const noticePlace=(f:PersonNoticeFact)=>places.find(p=>p.family_id===f.family_id);
    const held=new Set(heldNotices(work.person_notices??[],new Set(),f=>{
      const circle=noticePlace(f)?.circles?.seen.get(f.person_id);
      return circle?{circle,immediate:noticePlace(f)!.circles!.immediate.has(f.person_id)}:undefined;
    }));
    const heldIn=(family:string)=>(work.person_notices??[]).filter(f=>f.family_id===family&&held.has(f.outbox_id)).length;
    const families=work.counts.map(c=>({familyId:c.family_id,notifications:c.notifications-heldIn(c.family_id)+(answered.get(c.family_id)?.size??0),chat:c.chat}));
    return {rows:work.rows,unread:{status:'available',families,notifications:families.reduce((sum,c)=>sum+c.notifications,0)+(work.own_results??0),chat:families.reduce((sum,c)=>sum+c.chat,0)}};
  }
}
